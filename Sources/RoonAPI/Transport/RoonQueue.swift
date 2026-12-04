import Foundation

public struct RoonQueueItem: Decodable, Equatable, Identifiable, Sendable {
    /// Opaque identifier scoped to the current queue. Use it with `playFromHere`.
    public let id: Int
    public let length: Double?
    public let imageKey: String?
    public let oneLine: RoonDisplayLines?
    public let twoLine: RoonDisplayLines?
    public let threeLine: RoonDisplayLines?

    private enum CodingKeys: String, CodingKey {
        case length
        case id = "queue_item_id"
        case imageKey = "image_key"
        case oneLine = "one_line"
        case twoLine = "two_line"
        case threeLine = "three_line"
    }
}

/// A zero-based change to the preceding queue state. Apply changes in the order received.
public enum RoonQueueChange: Decodable, Equatable, Sendable {
    case insert(index: Int, items: [RoonQueueItem])
    case remove(index: Int, count: Int)
    case unknown(operation: String)

    private enum CodingKeys: String, CodingKey {
        case operation, index, items, count
    }

    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let operation = try fields.decode(String.self, forKey: .operation)
        switch operation {
        case "insert":
            self = .insert(
                index: try fields.decode(Int.self, forKey: .index),
                items: try fields.decode([RoonQueueItem].self, forKey: .items)
            )
        case "remove":
            self = .remove(
                index: try fields.decode(Int.self, forKey: .index),
                count: try fields.decode(Int.self, forKey: .count)
            )
        default:
            self = .unknown(operation: operation)
        }
    }
}

public enum RoonQueueEvent: Equatable, Sendable {
    case subscribed([RoonQueueItem])
    case changed([RoonQueueChange])
    case unsubscribed
    case unrecognized(name: String, body: Data?)
}

public enum RoonQueueError: Error, Equatable, Sendable, LocalizedError {
    case invalidChangeIndex
    case unsupportedChange(String)

    public var errorDescription: String? {
        switch self {
        case .invalidChangeIndex: "Roon returned a change outside the current queue."
        case let .unsupportedChange(operation): "Roon returned an unsupported queue operation: \(operation)."
        }
    }
}

/// Queue state maintained from one subscription. An invalid delta leaves the prior state intact.
public struct RoonQueueSnapshot: Equatable, Sendable {
    public private(set) var items: [RoonQueueItem]

    public init(items: [RoonQueueItem] = []) {
        self.items = items
    }

    public mutating func apply(_ event: RoonQueueEvent) throws {
        switch event {
        case let .subscribed(snapshot):
            items = snapshot
        case let .changed(changes):
            var updated = items
            for change in changes {
                switch change {
                case let .insert(index, items):
                    guard (0...updated.count).contains(index) else { throw RoonQueueError.invalidChangeIndex }
                    updated.insert(contentsOf: items, at: index)
                case let .remove(index, count):
                    let (end, overflow) = index.addingReportingOverflow(count)
                    guard index >= 0, count >= 0, !overflow, end <= updated.count else {
                        throw RoonQueueError.invalidChangeIndex
                    }
                    updated.removeSubrange(index..<end)
                case let .unknown(operation):
                    throw RoonQueueError.unsupportedChange(operation)
                }
            }
            items = updated
        case .unsubscribed:
            items.removeAll()
        case .unrecognized:
            break
        }
    }
}
