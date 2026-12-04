# RoonAPI

`RoonAPI` is a Swift 6 library for Roon extensions. It covers the public Roon Labs extension SDK, including server discovery and pairing, playback and queues, library browsing, artwork, audio input, extension settings and status, and hardware source and volume controls. [API coverage and examples](Docs/API.md)

Roon API Explorer is a macOS demo app for trying all 11 services. It opens with a simulated server and can connect to a real Roon Server on your network. [Demo app, build instructions, and service walkthrough](Demo/macOS/README.md)

## Integration

The package requires Swift 6 and targets macOS 13 or later. In Xcode, choose **File → Add Package Dependencies → Add Local**, select the directory containing `Package.swift`, and add the `RoonAPI` product to your target. With SwiftPM, add `.package(path: "../RoonAPI")` to the package dependencies and `.product(name: "RoonAPI", package: "RoonAPI")` to the target dependencies.

### Networking in a macOS app

Add a local network usage description to your app’s `Info.plist`. On macOS 15 or later, grant access from the system prompt or under **System Settings → Privacy & Security → Local Network**. With App Sandbox enabled, allow outgoing connections for WebSocket and incoming connections for UDP discovery. [Local network privacy](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy) · [App Sandbox networking entitlements](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.network.client)

```xml
<key>NSLocalNetworkUsageDescription</key>
<string>This app discovers and controls your Roon Server on the local network.</string>
```

Roon Server uses `ws://`. For local names such as `roon.local` or unqualified hostnames, declare local access with `NSAllowsLocalNetworking` under `NSAppTransportSecurity`. macOS 13 allows these local connections by default. On macOS 14 or later, if App Transport Security blocks a direct IP connection, use an exception for the exact IP passed to `connect`. Replace the address in the example with your server’s IP address and omit the port. [ATS and local networking](https://developer.apple.com/documentation/bundleresources/information-property-list/nsapptransportsecurity/nsallowslocalnetworking) · [Per-address exceptions](https://developer.apple.com/documentation/bundleresources/information-property-list/nsapptransportsecurity/nsexceptiondomains)

```xml
<key>NSAppTransportSecurity</key>
<dict>
    <key>NSAllowsLocalNetworking</key>
    <true/>
    <key>NSExceptionDomains</key>
    <dict>
        <key>192.168.1.50</key>
        <dict>
            <key>NSExceptionAllowsInsecureHTTPLoads</key>
            <true/>
        </dict>
    </dict>
</dict>
```

## Connect and authorize

Call `RoonDiscovery.discover()` to list servers on the local IPv4 network. Pass the chosen server’s address and advertised API port to `connect(host:port:)`. You can also supply a known address and API port directly. [SOOD discovery](https://github.com/RoonLabs/node-roon-api/blob/master/sood.js)

```swift
import Foundation
import RoonAPI

func findRoonServers() async throws -> [RoonDiscoveredServer] {
    let servers = try await RoonDiscovery.discover()
    for server in servers {
        print(server.name ?? server.host, server.port, server.uniqueID)
    }
    return servers
}

func makeRoonClient() throws -> RoonClient {
    let appSupport = try FileManager.default.url(
        for: .applicationSupportDirectory, in: .userDomainMask,
        appropriateFor: nil, create: true
    )
    let tokenFile = appSupport
        .appendingPathComponent("com.example.myremote", isDirectory: true)
        .appendingPathComponent("roon-tokens.json")
    return RoonClient(
        configuration: RoonExtension(
            extensionID: "com.example.myremote",
            displayName: "My Roon Remote",
            displayVersion: "1.0",
            publisher: "Example",
            email: "support@example.com"
        ),
        tokenStore: RoonFileTokenStore(url: tokenFile)
    )
}

func connect(to server: RoonDiscoveredServer, using client: RoonClient) async throws {
    let core = try await client.connect(host: server.host, port: server.port)
    print(core.displayName)
}
```

Use your application’s metadata and retain the same `extensionID` across releases. On first connection, enable the extension in **Roon → Settings → Extensions** while `connect` waits. The client then saves the server’s token in your app’s token store. Cancel the connection task or call `await client.disconnect()` to stop waiting. For continuous discovery, connections to multiple servers, and a persistent selection made in Roon, see the [extension host and pairing example](Docs/API.md#multiple-servers-and-pairing).

## Zones and playback

Use `getZones()` for the zones and currently playing tracks. `subscribeZones()` delivers an initial snapshot and subsequent updates, including playback position. Retain the task consuming the stream and call `observation.cancel()` when the view closes. [Roon transport service](https://github.com/RoonLabs/node-roon-api-transport/blob/master/lib.js)

```swift
func showRoonZones(using client: RoonClient) async throws {
    for zone in try await client.getZones() {
        print(zone.id, zone.displayName, zone.nowPlaying?.threeLine?.line1 ?? "—")
    }
}

func observeRoonZones(using client: RoonClient) -> Task<Void, Error> {
    Task {
        for try await event in try await client.subscribeZones() {
            switch event {
            case .subscribed(let zones):
                print("Zones", zones.map(\.displayName))
            case .changed(let changes):
                print("Positions", changes.seekChanged)
            default:
                break
            }
        }
    }
}

// Call this when the user requests playback in the selected zone.
func play(in zone: RoonZone, using client: RoonClient) async throws {
    try await client.control(.play, zoneOrOutputID: zone.id)
}
```

Use an **output ID**, such as `zone.outputs.first?.id`, to change volume or mute. Absolute values use the output’s scale, available through `output.volume`. The [queue example](Docs/API.md#playback-queue) shows how to follow queue changes and play from a selected item.

## Library and artwork

`browse` navigates a stack maintained by Roon. `load` retrieves a page from the current list. Keep the same hierarchy and, when applicable, the same `multiSessionKey` as you navigate. Use the item keys returned by Roon. [Roon browse service](https://roonlabs.github.io/node-roon-api/RoonApiBrowse.html)

```swift
func firstAlbumPage(using client: RoonClient) async throws -> RoonBrowsePage? {
    let root = try await client.browse(hierarchy: .albums, popAll: true)
    guard let list = root.list else { return nil }
    return try await client.load(hierarchy: .albums, level: list.level, offset: 0, count: 40)
}

func selectAlbumItem(
    _ item: RoonBrowseItem, in zone: RoonZone, using client: RoonClient
) async throws -> RoonBrowseResult? {
    guard let itemKey = item.itemKey else { return nil }
    return try await client.browse(hierarchy: .albums, itemKey: itemKey, zoneOrOutputID: zone.id)
}

func albumArtwork(for item: RoonBrowseItem, using client: RoonClient) async throws -> RoonImage? {
    guard let imageKey = item.imageKey else { return nil }
    return try await client.image(imageKey, scale: .fit, width: 300, height: 300)
}
```

Pass `page.nextOffset` to `load` for the next page. If a selection returns `action == .list`, load the items from that list. To start playback, present the actions returned by Roon, then call `selectAlbumItem` with the selected action and the same zone. Use `message` and `isError` to present any server message. The `.search` hierarchy provides items with an `inputPrompt`. Pass the entered text to `browse(input:)` along with the selected item’s key.

`image` and `imageViaHTTP` return artwork bytes and their MIME type. Use `imageURL` to hand the HTTP endpoint to your app’s image loader. A `nowPlaying` item can also carry an `imageKey`. [Roon image service](https://github.com/RoonLabs/node-roon-api-image/blob/master/lib.js)

## Verification and portability

Run the suite with `swift test`. On macOS, one-shot and continuous SOOD discovery and the read-only server identity request were verified against a real Roon Server. Authorization, settings and status requests, queue updates, and audio input events were exercised with a local WebSocket fixture.

The package and a consumer executable cross-compiled and linked for Linux arm64 and x86_64 with the Swift musl SDK. The C discovery layer compiled and linked for Windows x64. Native Linux and Windows execution, and compilation of the Swift module for Windows, remain unverified.

On Linux and Windows, FoundationNetworking requires libcurl with WebSocket support (`ws` and `wss`). Swift corelibs 6.3.3 needs libcurl 8.13 or later to receive fragmented binary messages reliably. The transport reassembles chunks up to 32 MiB per message. To use a different WebSocket implementation, supply a `RoonWebSocketTransport` through the `makeTransport` initializer argument. [FoundationNetworking WebSocket availability](https://raw.githubusercontent.com/swiftlang/swift-corelibs-foundation/main/Sources/_CFURLSessionInterface/CFURLSessionInterface.c) · [libcurl 8.13.0 WebSocket fixes](https://curl.se/ch/8.13.0.html)
