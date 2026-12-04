import Foundation

/// Provides a declarative extension settings screen in Roon.
public actor RoonSettingsService: RoonServiceProvider {
    public typealias GetHandler = @Sendable (_ current: RoonSettingsForm) async throws -> RoonSettingsForm
    public typealias Validation = @Sendable (
        _ values: [String: RoonJSONValue], _ current: RoonSettingsForm
    ) async throws -> RoonSettingsForm
    public typealias SaveHandler = @Sendable (_ validatedForm: RoonSettingsForm) async throws -> Void
    public typealias ButtonHandler = @Sendable (
        _ buttonID: RoonJSONValue, _ values: [String: RoonJSONValue]
    ) async throws -> RoonResponse
    public typealias RequestHandler = @Sendable (RoonServiceRequest) async throws -> RoonServiceResult

    private enum Handlers {
        case validated(Validation, SaveHandler?, ButtonHandler?)
        case custom(save: RequestHandler, button: RequestHandler?)
    }

    private struct MutationWaiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, any Error>
    }

    public nonisolated let serviceName = "com.roonlabs.settings:1"
    public nonisolated let subscriptionMethods: Set<String> = ["subscribe_settings"]
    public private(set) var settings: RoonSettingsForm
    private let getSettings: GetHandler?
    private let handlers: Handlers
    private var subscriptions = RoonProvidedSubscriptions()
    private var revision: UInt64 = 0
    private var mutationInProgress = false
    private var mutationWaiters: [MutationWaiter] = []

    /// Validate both real saves and dry runs. Return the form with validation errors attached and
    /// set `hasError` on failure. Persist valid saves using `onSave`, which is skipped for dry runs.
    /// The validation and persistence callbacks should return without calling `updateSettings`.
    public init(
        initialSettings: RoonSettingsForm,
        getSettings: GetHandler? = nil,
        validate: @escaping Validation,
        onSave: SaveHandler? = nil,
        onButton: ButtonHandler? = nil
    ) {
        settings = initialSettings
        self.getSettings = getSettings
        handlers = .validated(validate, onSave, onButton)
    }

    /// Supplies custom save and button handlers for extensions that need the full request, its
    /// originating server, or custom response names and bodies. Handlers control validation and
    /// persistence, and can call `updateSettings` to publish a changed form.
    public init(
        initialSettings: RoonSettingsForm,
        getSettings: GetHandler? = nil,
        saveSettings: @escaping RequestHandler,
        buttonPressed: RequestHandler? = nil
    ) {
        settings = initialSettings
        self.getSettings = getSettings
        handlers = .custom(save: saveSettings, button: buttonPressed)
    }

    /// Replaces the advertised form and sends a Changed event to open settings screens.
    public func updateSettings(_ form: RoonSettingsForm) async throws {
        try await beginMutation()
        defer { endMutation() }
        let changed = try form.response(named: "Changed")
        publish(form, changed: changed)
    }

    public func handle(_ request: RoonServiceRequest) async throws -> RoonServiceResult {
        switch request.method {
        case "get_settings", "subscribe_settings":
            let currentRevision = revision
            let loaded = try await getSettings?(settings)
            // A publication during the callback supersedes the older snapshot.
            let form = currentRevision == revision ? (loaded ?? settings) : settings
            if request.method == "get_settings" {
                return .complete(try form.response(named: "Success"))
            }
            let initial = try form.response(named: "Subscribed")
            return .stream(subscriptions.subscribe(initial: initial) { [weak self] id in
                await self?.removeSubscription(id)
            })
        case "save_settings":
            switch handlers {
            case let .custom(save, _):
                return try await save(request)
            case let .validated(validate, onSave, _):
                return .complete(try await saveSettings(request, validate: validate, onSave: onSave))
            }
        case "button_pressed":
            switch handlers {
            case let .custom(_, button?):
                return try await button(request)
            case let .validated(_, _, button?):
                return .complete(try await pressButton(request, handler: button))
            default:
                return .complete(.init(name: "InvalidRequest"))
            }
        default:
            return .complete(.init(name: "InvalidRequest"))
        }
    }

    private func saveSettings(
        _ message: RoonServiceRequest, validate: Validation, onSave: SaveHandler?
    ) async throws -> RoonResponse {
        guard let body = message.body,
              let request = try? JSONDecoder().decode(SaveRequest.self, from: body) else {
            return .init(name: "InvalidRequest")
        }
        if request.isDryRun == true {
            // A dry run always describes what Roon may display for this draft. It cannot change
            // the stored form or broadcast to another server's settings screen.
            let form = try await validate(request.settings.values, settings)
            return try form.response(named: form.hasError ? "NotValid" : "Success")
        }

        try await beginMutation()
        defer { endMutation() }
        let form = try await validate(request.settings.values, settings)
        let reply = try form.response(named: form.hasError ? "NotValid" : "Success")
        if !form.hasError {
            let changed = RoonResponse(name: "Changed", body: reply.body, contentType: reply.contentType)
            try Task.checkCancellation()
            try await onSave?(form)
            publish(form, changed: changed)
        }
        return reply
    }

    private func pressButton(_ request: RoonServiceRequest, handler: ButtonHandler) async throws -> RoonResponse {
        guard let body = request.body,
              let pressed = try? JSONDecoder().decode(ButtonRequest.self, from: body),
              pressed.buttonID != .null else {
            return .init(name: "InvalidRequest")
        }
        return try await handler(pressed.buttonID, pressed.settings?.values ?? settings.values)
    }

    private func publish(_ form: RoonSettingsForm, changed: RoonResponse) {
        revision &+= 1
        settings = form
        subscriptions.broadcast(changed)
    }

    private func beginMutation() async throws {
        try Task.checkCancellation()
        if mutationInProgress {
            let id = UUID()
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    mutationWaiters.append(MutationWaiter(id: id, continuation: continuation))
                }
            } onCancel: {
                Task { await self.cancelMutationWaiter(id) }
            }
        } else {
            mutationInProgress = true
        }
        do {
            try Task.checkCancellation()
        } catch {
            endMutation()
            throw error
        }
    }

    private func endMutation() {
        if mutationWaiters.isEmpty {
            mutationInProgress = false
        } else {
            mutationWaiters.removeFirst().continuation.resume()
        }
    }

    private func cancelMutationWaiter(_ id: UUID) {
        guard let index = mutationWaiters.firstIndex(where: { $0.id == id }) else { return }
        mutationWaiters.remove(at: index).continuation.resume(throwing: CancellationError())
    }

    private func removeSubscription(_ id: UUID) {
        subscriptions.remove(id)
    }

    private struct Draft: Decodable {
        let values: [String: RoonJSONValue]
    }

    private struct SaveRequest: Decodable {
        let settings: Draft
        let isDryRun: Bool?

        enum CodingKeys: String, CodingKey {
            case settings
            case isDryRun = "is_dry_run"
        }
    }

    private struct ButtonRequest: Decodable {
        let buttonID: RoonJSONValue
        let settings: Draft?

        enum CodingKeys: String, CodingKey {
            case buttonID = "buttonid"
            case settings
        }
    }
}
