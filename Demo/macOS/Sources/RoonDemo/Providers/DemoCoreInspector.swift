import Foundation
import RoonAPI
import SwiftUI

enum DemoProvidedService: String, CaseIterable, Identifiable {
    case status = "Status"
    case settings = "Settings"
    case source = "Source"
    case volume = "Volume"
    case pairing = "Pairing"
    case ping = "Ping"

    var id: Self { self }

    var serviceName: String {
        switch self {
        case .status: "com.roonlabs.status:1"
        case .settings: "com.roonlabs.settings:1"
        case .source: "com.roonlabs.sourcecontrol:1"
        case .volume: "com.roonlabs.volumecontrol:1"
        case .pairing: "com.roonlabs.pairing:1"
        case .ping: "com.roonlabs.ping:1"
        }
    }

    var query: String {
        switch self {
        case .status: "get_status"
        case .settings: "get_settings"
        case .source, .volume: "get_all"
        case .pairing: "get_pairing"
        case .ping: "ping"
        }
    }

    var subscription: String? {
        switch self {
        case .status: "status"
        case .settings: "settings"
        case .source, .volume: "controls"
        case .pairing: "pairing"
        case .ping: nil
        }
    }

    var queryTitle: String {
        switch self {
        case .status: "Get Status"
        case .settings: "Get Settings"
        case .source, .volume: "Get Controls"
        case .pairing: "Get Paired Server"
        case .ping: "Ping Extension"
        }
    }

    var subscriptionBody: [String: RoonJSONValue] {
        ["subscription_key": .string("explorer-provider-\(rawValue.lowercased())")]
    }
}

@MainActor
final class DemoCoreInspector: ObservableObject {
    struct Reply: Identifiable {
        let id = UUID()
        let method: String
        let status: String
        let payload: String?
    }

    @Published private(set) var listening: Set<DemoProvidedService> = []
    @Published private(set) var changingSubscriptions: Set<DemoProvidedService> = []
    @Published private(set) var replies: [Reply] = []
    @Published private(set) var error: String?
    private var subscriptions: [DemoProvidedService: Task<Void, Never>] = [:]
    private weak var core: DemoCore?

    func attach(_ core: DemoCore?) {
        guard self.core !== core else { return }
        if let prior = self.core {
            for service in listening {
                if let method = service.subscription {
                    Task { try? await Self.unsubscribe(prior, service: service, method: method) }
                }
            }
        }
        for task in subscriptions.values { task.cancel() }
        subscriptions.removeAll()
        listening.removeAll()
        changingSubscriptions.removeAll()
        replies.removeAll()
        error = nil
        self.core = core
    }

    func send(_ service: DemoProvidedService, _ method: String, body: [String: RoonJSONValue] = [:]) {
        guard let core else { return }
        error = nil
        Task {
            do {
                let stream = try await core.invoke("\(service.serviceName)/\(method)", body: body)
                for try await reply in stream {
                    guard self.core === core else { return }
                    record(reply, method: method)
                }
            } catch {
                if self.core === core { self.error = error.localizedDescription }
            }
        }
    }

    func toggleSubscription(for service: DemoProvidedService) {
        guard let core, let method = service.subscription,
              changingSubscriptions.insert(service).inserted else { return }
        error = nil
        if listening.contains(service) {
            Task {
                do {
                    let reply = try await Self.unsubscribe(core, service: service, method: method)
                    guard self.core === core else { return }
                    changingSubscriptions.remove(service)
                    if let reply { record(reply, method: "unsubscribe_\(method)") }
                    if reply?.name == "Unsubscribed" {
                        subscriptions.removeValue(forKey: service)?.cancel()
                        listening.remove(service)
                    }
                } catch {
                    if self.core === core {
                        changingSubscriptions.remove(service)
                        self.error = error.localizedDescription
                    }
                }
            }
        } else {
            listening.insert(service)
            subscriptions[service] = Task {
                do {
                    let stream = try await core.invoke(
                        "\(service.serviceName)/subscribe_\(method)",
                        body: service.subscriptionBody
                    )
                    for try await reply in stream {
                        guard self.core === core else { return }
                        if reply.name == "Subscribed" { changingSubscriptions.remove(service) }
                        record(reply, method: "subscribe_\(method)")
                    }
                } catch {
                    if self.core === core, !Task.isCancelled {
                        self.error = error.localizedDescription
                    }
                }
                if self.core === core, !Task.isCancelled {
                    changingSubscriptions.remove(service)
                    subscriptions.removeValue(forKey: service)
                    listening.remove(service)
                }
            }
        }
    }

    private static func unsubscribe(
        _ core: DemoCore, service: DemoProvidedService, method: String
    ) async throws -> RoonResponse? {
        let stream = try await core.invoke(
            "\(service.serviceName)/unsubscribe_\(method)",
            body: service.subscriptionBody
        )
        for try await reply in stream where reply.isComplete { return reply }
        return nil
    }

    private func record(_ reply: RoonResponse, method: String) {
        let payload = reply.body.map { data in
            if let value = try? JSONSerialization.jsonObject(with: data),
               let pretty = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]),
               let text = String(data: pretty, encoding: .utf8) {
                return text
            }
            return String(data: data, encoding: .utf8) ?? "\(data.count) bytes"
        }
        let frame = reply.isComplete ? "COMPLETE" : "CONTINUE"
        replies.insert(.init(method: method, status: "\(frame) \(reply.name)", payload: payload), at: 0)
        if replies.count > 16 { replies.removeLast() }
    }
}
