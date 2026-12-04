import CRoonDiscovery
import Foundation

enum SOOD {
    // Extension API service from RoonLabs/node-roon-api, lib.js.
    static let serviceID = "00720724-5143-4a9b-abac-0e50cba674bb"
    private static let header: [UInt8] = [0x53, 0x4F, 0x4F, 0x44, 2]
    private static let queryType: UInt8 = 0x51
    private static let replyType: UInt8 = 0x52

    static func query(transactionID: String) -> [UInt8] {
        var packet = header + [queryType]
        for (key, value) in [("query_service_id", serviceID), ("_tid", transactionID)] {
            packet.append(UInt8(key.utf8.count))
            packet.append(contentsOf: key.utf8)
            let length = value.utf8.count
            precondition(length < 65_535)
            packet.append(UInt8(length >> 8))
            packet.append(UInt8(truncatingIfNeeded: length))
            packet.append(contentsOf: value.utf8)
        }
        return packet
    }

    static func server(from packet: ArraySlice<UInt8>, sender: String) -> RoonDiscoveredServer? {
        guard packet.starts(with: header + [replyType]) else { return nil }
        var cursor = packet.startIndex + 6
        var properties: [String: String] = [:]

        while cursor < packet.endIndex {
            let keyLength = Int(packet[cursor])
            cursor += 1
            guard keyLength > 0, cursor + keyLength + 2 <= packet.endIndex,
                  let key = String(bytes: packet[cursor..<(cursor + keyLength)], encoding: .utf8) else {
                return nil
            }
            cursor += keyLength

            let valueLength = (Int(packet[cursor]) << 8) | Int(packet[cursor + 1])
            cursor += 2
            if valueLength == 65_535 {
                properties.removeValue(forKey: key)
                continue
            }
            guard cursor + valueLength <= packet.endIndex,
                  let value = String(bytes: packet[cursor..<(cursor + valueLength)], encoding: .utf8) else {
                return nil
            }
            cursor += valueLength
            properties[key] = value
        }

        guard properties["service_id"] == serviceID,
              let uniqueID = properties["unique_id"], !uniqueID.isEmpty,
              let port = properties["http_port"].flatMap(Int.init), (1...65_535).contains(port) else {
            return nil
        }
        let host = properties["_replyaddr"].flatMap { address in
            // SOOD can override the IPv4 source address of a forwarded reply.
            rd_is_ipv4(address) != 0 && !address.utf8.contains(0) ? address : nil
        } ?? sender
        return RoonDiscoveredServer(
            uniqueID: uniqueID, host: host, port: port, name: properties["name"]
        )
    }
}
