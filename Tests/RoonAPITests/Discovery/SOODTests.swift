import Testing
@testable import RoonAPI

struct SOODTests {
    @Test func writesVersionTwoQueryWithServiceAndTransactionID() {
        let expected = Array("SOOD".utf8) + [2, 0x51, 16]
            + Array("query_service_id".utf8) + [0, 36]
            + Array("00720724-5143-4a9b-abac-0e50cba674bb".utf8) + [4]
            + Array("_tid".utf8) + [0, 4] + Array("test".utf8)

        #expect(SOOD.query(transactionID: "test") == expected)
    }

    @Test func decodesOptionalNameAndForwardedIPv4Address() throws {
        let packet = reply([("name", "Salon 🎵"), ("_replyaddr", "192.0.2.2"), ("_replyport", "9003")])
        let server = try #require(SOOD.server(from: packet[...], sender: "192.0.2.1"))
        #expect(server.host == "192.0.2.2")
        #expect(server.port == 9_100)
        #expect(server.uniqueID == "server-1")
        #expect(server.name == "Salon 🎵")
    }

    @Test func usesDatagramSourceWhenForwardAddressIsAbsentOrInvalid() throws {
        let absent = try #require(SOOD.server(from: reply([])[...], sender: "192.0.2.1"))
        let invalid = try #require(
            SOOD.server(from: reply([("_replyaddr", "192.0.2.4\0suffix")])[...], sender: "192.0.2.1")
        )
        #expect(absent.host == invalid.host)
        #expect(absent.host == "192.0.2.1")
        #expect(absent.name == nil)
    }

    @Test func rejectsUnrelatedPacketsAndInvalidEndpoints() {
        #expect(SOOD.server(from: SOOD.query(transactionID: "test")[...], sender: "192.0.2.1") == nil)
        for field in [("service_id", "unrelated"), ("unique_id", ""), ("http_port", "-1"), ("http_port", "65536")] {
            #expect(SOOD.server(from: reply([field])[...], sender: "192.0.2.1") == nil)
        }
    }

    @Test func rejectsTruncatedAndInvalidFields() {
        let packet = reply([])
        let trailing: [[UInt8]] = [
            [0],
            [2, 0x61],
            [1, 0x61, 0],
            [1, 0x61, 0, 2, 0x61],
            [1, 0x61, 0, 1, 0xff]
        ]
        for field in trailing {
            #expect(SOOD.server(from: (packet + field)[...], sender: "192.0.2.1") == nil)
        }
    }

    @Test func acceptsNullPropertyAndSliceWithNonzeroStartIndex() throws {
        let packet: [UInt8] = [0xff] + reply([("name", nil)])
        let server = try #require(SOOD.server(from: packet.dropFirst(), sender: "192.0.2.1"))
        #expect(server.name == nil)
    }

    @Test func nonpositiveTimeoutReturnsWithoutNetworkAccess() async throws {
        let servers = try await RoonDiscovery.discover(timeout: .zero)
        #expect(servers.isEmpty)
    }

    private func reply(_ additionalFields: [(String, String?)]) -> [UInt8] {
        let base: [(String, String?)] = [
            ("service_id", "00720724-5143-4a9b-abac-0e50cba674bb"),
            ("unique_id", "server-1"),
            ("http_port", "9100")
        ]
        var packet = Array("SOOD".utf8) + [2, 0x52]
        for (key, value) in base + additionalFields {
            packet.append(UInt8(key.utf8.count))
            packet += key.utf8
            if let value {
                packet += [UInt8(value.utf8.count >> 8), UInt8(truncatingIfNeeded: value.utf8.count)]
                packet += value.utf8
            } else {
                packet += [0xff, 0xff]
            }
        }
        return packet
    }
}
