import Foundation
import Testing
@testable import RoonAPI

struct RoonLibraryTests {
    @Test
    func browsesPageAndSelectsOpaquePlaybackAction() async throws {
        let transport = LibraryTransport()
        let client = makeClient(transport)
        try await client.connect(host: "127.0.0.1", port: 9555)

        let root = try await client.browse(hierarchy: .albums, multiSessionKey: "player", popAll: true)
        #expect(root.action == .list)
        #expect(root.list?.title == "Albums")
        #expect(root.list?.imageKey == "album-art")

        let items = try await client.load(
            hierarchy: .albums, multiSessionKey: "player", level: root.list?.level, offset: 2, count: 2
        )
        #expect(items.nextOffset == 4)
        #expect(items.items.first?.hint == .actionList)
        #expect(items.items.last?.hint == nil)

        let itemKey = try #require(items.items.first?.itemKey)
        let actions = try await client.browse(
            hierarchy: .albums, multiSessionKey: "player", itemKey: itemKey, zoneOrOutputID: "zone-1"
        )
        #expect(actions.action == .list)
        #expect(actions.list?.hint == .actionList)

        let page = try await client.load(hierarchy: .albums, multiSessionKey: "player", level: actions.list?.level)
        #expect(page.items.first?.hint == .action)
        #expect(page.nextOffset == nil)
        let actionKey = try #require(page.items.first?.itemKey)
        let result = try await client.browse(
            hierarchy: .albums, multiSessionKey: "player", itemKey: actionKey, zoneOrOutputID: "zone-1"
        )
        #expect(result.action == .message)
        #expect(result.message == "Now playing")
        #expect(result.isError == false)

        let requests = await transport.requests()
        #expect(requests.map(\.name) == [
            "com.roonlabs.browse:1/browse", "com.roonlabs.browse:1/load",
            "com.roonlabs.browse:1/browse", "com.roonlabs.browse:1/load", "com.roonlabs.browse:1/browse"
        ])
        let rootRequest = try json(requests[0])
        #expect(rootRequest["hierarchy"] as? String == "albums")
        #expect(rootRequest["multi_session_key"] as? String == "player")
        #expect(rootRequest["pop_all"] as? Bool == true)
        #expect(rootRequest["item_key"] == nil)
        let loadRequest = try json(requests[1])
        #expect(loadRequest["level"] as? Int == 0)
        #expect(loadRequest["offset"] as? Int == 2)
        #expect(loadRequest["count"] as? Int == 2)
        let actionRequest = try json(requests[4])
        #expect(actionRequest["item_key"] as? String == "opaque:action/é")
        #expect(actionRequest["zone_or_output_id"] as? String == "zone-1")

        await client.disconnect()
    }

    @Test
    func loadsBinaryArtworkAndReportsServiceErrors() async throws {
        let transport = LibraryTransport()
        let client = makeClient(transport)
        try await client.connect(host: "127.0.0.1", port: 9555)

        let image = try await client.image("album-art", scale: .fit, width: 300, height: 200, format: .png)
        #expect(image.data == LibraryTransport.imageBytes)
        #expect(image.contentType == "image/png")
        let requests = await transport.requests()
        let request = try #require(requests.first)
        #expect(request.name == "com.roonlabs.image:1/get_image")
        let arguments = try json(request)
        #expect(arguments["image_key"] as? String == "album-art")
        #expect(arguments["format"] as? String == "image/png")
        #expect(arguments["scale"] as? String == "fit")
        #expect(arguments["width"] as? Int == 300)
        #expect(arguments["height"] as? Int == 200)

        await #expect(throws: RoonClientError.serviceResponse("NotFound")) {
            try await client.image("unknown")
        }
        await client.disconnect()
    }

    @Test
    func artworkURLUsesRegisteredHTTPPortAndEncodesTheKeyAsOneSegment() async throws {
        let transport = LibraryTransport()
        let client = makeClient(transport)
        try await client.connect(host: "::1", port: 9555)
        let url = try await client.imageURL("art/été?#%", scale: .fill, width: 300, height: 200, format: .jpeg)

        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.scheme == "http")
        #expect(components.port == 9556)
        #expect(url.absoluteString.hasPrefix("http://[::1]:9556/"))
        #expect(components.percentEncodedPath == "/api/image/art%2F%C3%A9t%C3%A9%3F%23%25")
        #expect(components.queryItems == [
            .init(name: "scale", value: "fill"),
            .init(name: "width", value: "300"),
            .init(name: "height", value: "200"),
            .init(name: "format", value: "image/jpeg"),
        ])
        #expect(components.fragment == nil)
        #expect(try await client.imageURL("album-art").query == nil)
        await client.disconnect()
    }

    @Test
    func preservesInputPromptsAndUnknownBrowseActions() throws {
        let bytes = Data("""
        {
            "action":"future_action",
            "item":{
                "title":"Search",
                "item_key":"search-key",
                "input_prompt":{"prompt":"Search albums","action":"Go","value":"Björk","is_password":false}
            }
        }
        """.utf8)
        let result = try JSONDecoder().decode(RoonBrowseResult.self, from: bytes)
        #expect(result.action == .unknown("future_action"))
        #expect(result.item?.inputPrompt?.value == "Björk")
        #expect(result.item?.inputPrompt?.isPassword == false)
    }

    @Test
    func refusesConflictingBrowseOptionsAndMissingImageDimensions() async {
        let client = makeClient(LibraryTransport())
        await #expect(throws: RoonLibraryError.conflictingBrowseOptions) {
            try await client.browse(itemKey: "invalid", popAll: true)
        }
        await #expect(throws: RoonLibraryError.invalidImageDimensions) {
            try await client.image("album-art", scale: .fit, width: 300)
        }
    }

    private func makeClient(_ transport: LibraryTransport) -> RoonClient {
        RoonClient(
            configuration: RoonExtension(
                extensionID: "org.example.tests.library", displayName: "Swift Library Tests",
                displayVersion: "1.0", publisher: "Example", email: "tests@example.org"
            ),
            makeTransport: { _ in transport }
        )
    }

    private func json(_ message: MOOMessage) throws -> [String: Any] {
        let body = try #require(message.body)
        return try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
    }
}

private actor LibraryTransport: RoonWebSocketTransport {
    static let imageBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0xFF, 0x0A, 0x0A])

    private var sentRequests: [MOOMessage] = []
    private var incoming: [Data] = []
    private var waiter: CheckedContinuation<Data, any Error>?
    private var closed = false

    func requests() -> [MOOMessage] { sentRequests }

    func send(_ bytes: Data) async throws {
        let message = try MOOMessage(decoding: bytes)
        let (kind, status, body, contentType) = try response(to: message)
        let packet = try MOOMessage(
            kind: kind, name: status, requestID: message.requestID, body: body, contentType: contentType
        ).encoded()
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: packet)
        } else {
            incoming.append(packet)
        }
    }

    func receive() async throws -> Data {
        if !incoming.isEmpty { return incoming.removeFirst() }
        if closed { throw RoonClientError.disconnected }
        return try await withCheckedThrowingContinuation { waiter = $0 }
    }

    func close() async {
        closed = true
        waiter?.resume(throwing: RoonClientError.disconnected)
        waiter = nil
    }

    private func response(to message: MOOMessage) throws -> (MOOMessage.Kind, String, Data?, String?) {
        switch message.name {
        case "com.roonlabs.registry:1/info":
            return (.complete, "Success", Data(#"{"core_id":"mock-core"}"#.utf8), "application/json")
        case "com.roonlabs.registry:1/register":
            let body = Data(#"{"core_id":"mock-core","display_name":"Mock Core","token":"mock-token","http_port":9556}"#.utf8)
            return (.continue, "Registered", body, "application/json")
        default:
            sentRequests.append(message)
        }

        let arguments = try JSONSerialization.jsonObject(with: message.body ?? Data()) as? [String: Any]
        switch message.name {
        case "com.roonlabs.browse:1/browse":
            switch arguments?["item_key"] as? String {
            case "opaque:item/é": return ok(#"{"action":"list","list":{"title":"Actions","count":1,"level":1,"hint":"action_list"}}"#)
            case "opaque:action/é": return ok(#"{"action":"message","message":"Now playing","is_error":false}"#)
            default: return ok(#"{"action":"list","list":{"title":"Albums","count":5,"level":0,"image_key":"album-art"}}"#)
            }
        case "com.roonlabs.browse:1/load":
            if arguments?["level"] as? Int == 1 {
                return ok(#"""
                {
                    "items":[{"title":"Play","item_key":"opaque:action/é","hint":"action"}],
                    "offset":0,"list":{"title":"Actions","count":1,"level":1,"hint":"action_list"}
                }
                """#)
            }
            return ok(#"""
            {
                "items":[
                    {"title":"Album","item_key":"opaque:item/é","hint":"action_list"},
                    {"title":"Section","hint":"future_hint"}
                ],
                "offset":2,"list":{"title":"Albums","count":5,"level":0}
            }
            """#)
        case "com.roonlabs.image:1/get_image":
            if arguments?["image_key"] as? String == "album-art" {
                return (.complete, "Success", Self.imageBytes, "image/png")
            }
            return (.complete, "NotFound", nil, nil)
        default:
            return (.complete, "InvalidRequest", nil, nil)
        }
    }

    private func ok(_ json: String) -> (MOOMessage.Kind, String, Data?, String?) {
        (.complete, "Success", Data(json.utf8), "application/json")
    }
}
