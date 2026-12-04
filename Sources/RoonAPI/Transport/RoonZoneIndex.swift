/// Keeps each subscription's snapshot independent so updates from concurrent
/// subscriptions cannot replay an older delta over a newer snapshot.
struct RoonZoneIndex {
    private var snapshots: [UInt64: [String: RoonZone]] = [:]
    private var subscriptionOrder: [UInt64] = []

    private var current: [String: RoonZone] {
        guard let id = subscriptionOrder.last else { return [:] }
        return snapshots[id] ?? [:]
    }

    func zone(withID zoneID: String) -> RoonZone? {
        current[zoneID]
    }

    func zone(containingOutputID outputID: String) -> RoonZone? {
        current.values.zone(containingOutputID: outputID)
    }

    mutating func receive(_ reply: RoonResponse, subscriptionID: UInt64) {
        guard let event = try? RoonZoneEvent(response: reply) else {
            end(subscriptionID: subscriptionID)
            return
        }
        switch event {
        case let .subscribed(zones):
            end(subscriptionID: subscriptionID)
            snapshots[subscriptionID] = Dictionary(zones.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
            subscriptionOrder.append(subscriptionID)
        case let .changed(changes):
            guard snapshots[subscriptionID] != nil else { return }
            for id in changes.removedIDs { snapshots[subscriptionID]?[id] = nil }
            for zone in changes.added { snapshots[subscriptionID]?[zone.id] = zone }
            for zone in changes.changed { snapshots[subscriptionID]?[zone.id] = zone }
            for seek in changes.seekChanged { snapshots[subscriptionID]?[seek.zoneID]?.applySeekChange(seek) }
        case .unsubscribed:
            end(subscriptionID: subscriptionID)
        case .unrecognized:
            break
        }
    }

    mutating func end(subscriptionID: UInt64) {
        snapshots[subscriptionID] = nil
        subscriptionOrder.removeAll { $0 == subscriptionID }
    }
}
