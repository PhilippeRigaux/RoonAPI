import Foundation

public enum RoonTransportControl: String, Sendable {
    case play
    case pause
    case playPause = "playpause"
    case stop
    case previous
    case next
}

public enum RoonSeekMode: String, Sendable {
    case absolute
    case relative
}

public enum RoonVolumeMode: String, Sendable {
    case absolute
    case relative
    case relativeStep = "relative_step"
}

public enum RoonLoopMode: String, Sendable {
    case loop
    case loopOne = "loop_one"
    case disabled
    case next
}

private let transportService = "com.roonlabs.transport:2"

public extension RoonClient {
    func getZones() async throws -> [RoonZone] {
        let response = try await request("\(transportService)/get_zones")
        try response.requireSuccess()
        return try decodeTransportBody(ZoneSnapshot.self, from: response.body).zones
    }

    func getOutputs() async throws -> [RoonOutput] {
        let response = try await request("\(transportService)/get_outputs")
        try response.requireSuccess()
        return try decodeTransportBody(OutputSnapshot.self, from: response.body).outputs
    }

    /// Returns a zone from the active zones subscription, after Roon has sent its initial snapshot.
    func zone(withID zoneID: String) -> RoonZone? {
        zoneIndex.zone(withID: zoneID)
    }

    /// Resolves the latest zone containing an output from the active zones subscription.
    func zone(containingOutputID outputID: String) -> RoonZone? {
        zoneIndex.zone(containingOutputID: outputID)
    }

    /// Resolves the current snapshot of a previously selected zone.
    func zone(matching zone: RoonZone) -> RoonZone? {
        self.zone(withID: zone.id)
    }

    /// Resolves an output using its zone ID, falling back to membership in the active snapshot.
    func zone(matching output: RoonOutput) -> RoonZone? {
        zone(withID: output.zoneID) ?? zone(containingOutputID: output.id)
    }

    /// Delivers the initial snapshot and subsequent updates, including seek position changes.
    func subscribeZones() async throws -> AsyncThrowingStream<RoonZoneEvent, Error> {
        let responses = try await subscribe("\(transportService)/subscribe_zones")
        return transportEvents(responses, transform: RoonZoneEvent.init(response:))
    }

    /// Delivers the initial snapshot and subsequent updates, including output volume changes.
    func subscribeOutputs() async throws -> AsyncThrowingStream<RoonOutputEvent, Error> {
        let responses = try await subscribe("\(transportService)/subscribe_outputs")
        return transportEvents(responses, transform: RoonOutputEvent.init(response:))
    }

    /// Delivers up to `maxItemCount` upcoming entries followed by ordered queue changes.
    /// Cancel the consuming task to send Roon's `unsubscribe_queue` request.
    func subscribeQueue(
        zoneOrOutputID: String, maxItemCount: Int
    ) async throws -> AsyncThrowingStream<RoonQueueEvent, Error> {
        let body = try JSONSerialization.data(withJSONObject: [
            "zone_or_output_id": zoneOrOutputID,
            "max_item_count": maxItemCount,
        ])
        let responses = try await subscribe("\(transportService)/subscribe_queue", body: body)
        return transportEvents(responses, transform: RoonQueueEvent.init(response:))
    }

    /// Starts playback from an item returned by the queue subscription for this zone or output.
    @discardableResult
    func playFromHere(zoneOrOutputID: String, queueItemID: Int) async throws -> RoonResponse {
        let body = try JSONSerialization.data(withJSONObject: [
            "zone_or_output_id": zoneOrOutputID,
            "queue_item_id": queueItemID,
        ])
        let response = try await request("\(transportService)/play_from_here", body: body)
        try response.requireSuccess()
        return response
    }

    func control(_ control: RoonTransportControl, zoneOrOutputID: String) async throws {
        try await transportCommand("control", [
            "zone_or_output_id": zoneOrOutputID,
            "control": control.rawValue,
        ])
    }

    func pauseAll() async throws {
        try await transportCommand("pause_all")
    }

    /// Seeks in seconds from the beginning of the track or relative to the current position.
    func seek(zoneOrOutputID: String, seconds: Double, mode: RoonSeekMode = .absolute) async throws {
        try await transportCommand("seek", [
            "zone_or_output_id": zoneOrOutputID,
            "how": mode.rawValue,
            "seconds": seconds,
        ])
    }

    /// Changes an individual output's volume in the units reported by that output.
    func changeVolume(outputID: String, value: Double, mode: RoonVolumeMode = .absolute) async throws {
        try await transportCommand("change_volume", [
            "output_id": outputID,
            "how": mode.rawValue,
            "value": value,
        ])
    }

    func setMuted(_ muted: Bool, outputID: String) async throws {
        try await transportCommand("mute", [
            "output_id": outputID,
            "how": muted ? "mute" : "unmute",
        ])
    }

    func setAllMuted(_ muted: Bool) async throws {
        try await transportCommand("mute_all", ["how": muted ? "mute" : "unmute"])
    }

    /// Updates the supplied settings on the target zone.
    func changeSettings(
        zoneOrOutputID: String,
        shuffle: Bool? = nil,
        autoRadio: Bool? = nil,
        loop: RoonLoopMode? = nil
    ) async throws {
        var options: [String: Any] = ["zone_or_output_id": zoneOrOutputID]
        options["shuffle"] = shuffle
        options["auto_radio"] = autoRadio
        options["loop"] = loop?.rawValue
        try await transportCommand("change_settings", options)
    }

    /// The first output's zone supplies the queue for the new group.
    func groupOutputs(_ outputIDs: [String]) async throws {
        try await transportCommand("group_outputs", ["output_ids": outputIDs])
    }

    func ungroupOutputs(_ outputIDs: [String]) async throws {
        try await transportCommand("ungroup_outputs", ["output_ids": outputIDs])
    }

    func transferZone(from sourceID: String, to destinationID: String) async throws {
        try await transportCommand("transfer_zone", [
            "from_zone_or_output_id": sourceID,
            "to_zone_or_output_id": destinationID,
        ])
    }

    func standby(outputID: String, controlKey: String? = nil) async throws {
        try await changeSourceControl("standby", outputID: outputID, controlKey: controlKey)
    }

    func toggleStandby(outputID: String, controlKey: String? = nil) async throws {
        try await changeSourceControl("toggle_standby", outputID: outputID, controlKey: controlKey)
    }

    func convenienceSwitch(outputID: String, controlKey: String? = nil) async throws {
        try await changeSourceControl("convenience_switch", outputID: outputID, controlKey: controlKey)
    }

    private func changeSourceControl(_ method: String, outputID: String, controlKey: String?) async throws {
        var options = ["output_id": outputID]
        options["control_key"] = controlKey
        try await transportCommand(method, options)
    }

    private func transportCommand(_ method: String, _ options: [String: Any]? = nil) async throws {
        let body = try options.map { try JSONSerialization.data(withJSONObject: $0) }
        let response = try await request("\(transportService)/\(method)", body: body)
        try response.requireSuccess()
    }
}

private struct ZoneSnapshot: Decodable {
    let zones: [RoonZone]
}

private struct OutputSnapshot: Decodable {
    let outputs: [RoonOutput]
}

private struct QueueItems: Decodable {
    let items: [RoonQueueItem]
}

private struct QueueChanges: Decodable {
    let changes: [RoonQueueChange]
}

private func decodeTransportBody<Value: Decodable>(_ type: Value.Type, from data: Data?) throws -> Value {
    guard let data else {
        throw DecodingError.valueNotFound(type, .init(codingPath: [], debugDescription: "Missing Roon transport response body"))
    }
    return try JSONDecoder().decode(type, from: data)
}

extension RoonZoneEvent {
    init(response: RoonResponse) throws {
        switch response.name {
        case "Subscribed":
            self = .subscribed(try decodeTransportBody(ZoneSnapshot.self, from: response.body).zones)
        case "Changed":
            self = .changed(try decodeTransportBody(RoonZoneChanges.self, from: response.body))
        case "Unsubscribed":
            self = .unsubscribed
        default:
            self = .unrecognized(name: response.name, body: response.body)
        }
    }
}

extension RoonOutputEvent {
    init(response: RoonResponse) throws {
        switch response.name {
        case "Subscribed":
            self = .subscribed(try decodeTransportBody(OutputSnapshot.self, from: response.body).outputs)
        case "Changed":
            self = .changed(try decodeTransportBody(RoonOutputChanges.self, from: response.body))
        case "Unsubscribed":
            self = .unsubscribed
        default:
            self = .unrecognized(name: response.name, body: response.body)
        }
    }
}

extension RoonQueueEvent {
    init(response: RoonResponse) throws {
        switch response.name {
        case "Subscribed":
            self = .subscribed(try decodeTransportBody(QueueItems.self, from: response.body).items)
        case "Changed":
            self = .changed(try decodeTransportBody(QueueChanges.self, from: response.body).changes)
        case "Unsubscribed":
            self = .unsubscribed
        default:
            self = .unrecognized(name: response.name, body: response.body)
        }
    }
}

private func transportEvents<Event: Sendable>(
    _ responses: AsyncThrowingStream<RoonResponse, Error>,
    transform: @escaping @Sendable (RoonResponse) throws -> Event
) -> AsyncThrowingStream<Event, Error> {
    let (stream, continuation) = AsyncThrowingStream<Event, Error>.makeStream(bufferingPolicy: .bufferingOldest(256))
    let task = Task {
        do {
            for try await response in responses {
                switch continuation.yield(try transform(response)) {
                case .enqueued:
                    break
                case .dropped:
                    throw RoonClientError.subscriptionOverflow
                case .terminated:
                    return
                @unknown default:
                    return
                }
            }
            continuation.finish()
        } catch {
            continuation.finish(throwing: error)
        }
    }
    continuation.onTermination = { _ in task.cancel() }
    return stream
}
