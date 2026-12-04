# Roon extension API

The package covers all eleven services in the public Roon Labs extension SDK. The table shows which side initiates each request. The extension advertises the services it provides when it registers with Roon. RAAT and vendor SDKs are available through separate Roon partner programs. [Public extension SDK](https://github.com/RoonLabs/node-roon-api/blob/055dae6/README.md) · [RAAT program](https://help.roonlabs.com/portal/en/kb/articles/raat)

The macOS demo shows where to exercise each method and inspect its messages. [Roon API Explorer](../Demo/macOS/README.md)

| Service | Request direction | Protocol methods | Swift API |
|---|---|---|---|
| `com.roonlabs.registry:1` | Extension → Core | `info`, `register` | `RoonClient.connect`, `RoonExtension`, `RoonTokenStore`. [Roon Labs](https://github.com/RoonLabs/node-roon-api/blob/055dae6/lib.js) |
| `com.roonlabs.ping:1` | Core → extension | `ping` | Automatic reply from `RoonClient`. [Roon Labs](https://github.com/RoonLabs/node-roon-api/blob/055dae6/lib.js) |
| `com.roonlabs.pairing:1` | Core → extension | `get_pairing`, `pair`, `subscribe_pairing`, `unsubscribe_pairing` | `RoonPairing`, shared across the extension’s connections. [Roon Labs](https://github.com/RoonLabs/node-roon-api/blob/055dae6/lib.js) |
| `com.roonlabs.transport:2` | Extension → Core | `get_zones`, `get_outputs`, `subscribe_zones`, `unsubscribe_zones`, `subscribe_outputs`, `unsubscribe_outputs`, `subscribe_queue`, `unsubscribe_queue`, `play_from_here`, `control`, `seek`, `pause_all`, `change_volume`, `mute`, `mute_all`, `change_settings`, `group_outputs`, `ungroup_outputs`, `transfer_zone`, `standby`, `toggle_standby`, `convenience_switch` | `RoonClient` transport methods and zone, output, and queue models. [Roon Labs](https://github.com/RoonLabs/node-roon-api-transport/blob/2ee6000/lib.js) |
| `com.roonlabs.browse:1` | Extension → Core | `browse`, `load` | `RoonClient.browse` and `load`. [Roon Labs](https://github.com/RoonLabs/node-roon-api-browse/blob/98adcba/lib.js) |
| `com.roonlabs.image:1` | Extension → Core | `get_image` and HTTP `GET /api/image/<image_key>` | `RoonClient.image`, `imageViaHTTP` and `imageURL`. [Roon Labs](https://github.com/RoonLabs/node-roon-api-image/blob/a5f0efa/lib.js) |
| `com.roonlabs.audioinput:1` | Extension → Core | `begin_session`, `end_session`, `play`, `clear`, `update_track_info`, `update_transport_controls` | `beginAudioInputSession`, `endAudioInputSession`, `playAudioInput`, `clearAudioInput`, `updateAudioInputTrackInfo`, `updateAudioInputTransportControls`. [Roon Labs](https://github.com/RoonLabs/node-roon-api-audioinput/blob/21ff59e/lib.js) |
| `com.roonlabs.status:1` | Core → extension | `get_status`, `subscribe_status`, `unsubscribe_status` | `RoonStatusService` and `setStatus`. [Roon Labs](https://github.com/RoonLabs/node-roon-api-status/blob/504c918/lib.js) |
| `com.roonlabs.settings:1` | Core → extension | `get_settings`, `save_settings`, `button_pressed`, `subscribe_settings`, `unsubscribe_settings` | `RoonSettingsService`, `RoonSettingsForm` and `updateSettings`. [Roon Labs](https://github.com/RoonLabs/node-roon-api-settings/blob/67cd8ca/lib.js) |
| `com.roonlabs.sourcecontrol:1` | Core → extension | `get_all`, `standby`, `convenience_switch`, `subscribe_controls`, `unsubscribe_controls` | `RoonSourceControlService` and `RoonControlDevice`. [Roon Labs](https://github.com/RoonLabs/node-roon-api-source-control/blob/fab2ba3/lib.js) |
| `com.roonlabs.volumecontrol:1` | Core → extension | `get_all`, `set_volume`, `set_mute`, `subscribe_controls`, `unsubscribe_controls` | `RoonVolumeControlService` and `RoonControlDevice`. [Roon Labs](https://github.com/RoonLabs/node-roon-api-volume-control/blob/56315d9/lib.js) |

## Multiple servers and pairing

Use `RoonClient` for one direct connection or `RoonExtensionHost` to discover and connect to multiple servers. Host events report authorized servers. If your extension acts on the single server selected in Roon, share one `RoonPairing` across connections and observe its `.paired` and `.unpaired` events. A server can become unavailable while remaining selected for the next connection.

```swift
import Foundation
import RoonAPI

func makeExtensionHost(
    configuration: RoonExtension,
    dataDirectory: URL,
    services: [any RoonServiceProvider] = []
) throws -> RoonExtensionHost {
    let tokens = RoonFileTokenStore(url: dataDirectory.appendingPathComponent("tokens.json"))
    let pairing = try RoonPairing(persistingTo: dataDirectory.appendingPathComponent("pairing.json"))
    return RoonExtensionHost(
        configuration: configuration,
        tokenStore: tokens,
        providedServices: services,
        pairing: pairing
    )
}

func discoverAndObserve(_ host: RoonExtensionHost) -> Task<Void, Never> {
    Task {
        let events = await host.events()
        await host.startDiscovery()
        for await event in events {
            switch event {
            case let .found(connection):
                print(connection.core.displayName)
            case let .paired(connection):
                print("Paired", connection.core.displayName)
            default:
                break
            }
        }
    }
}

func stopExtensionHost(_ host: RoonExtensionHost, observation: Task<Void, Never>) async {
    observation.cancel()
    await host.stopDiscovery()
    await host.disconnectAll()
}
```

`stopDiscovery()` leaves the connections open. `disconnectAll()` also closes connections awaiting authorization. Use `await host.pairedConnection` for the selected client, or call `host.connect(host:port:)` with a known endpoint. Without pairing, observe host events and choose the client for each server. Store tokens and pairing data in a private directory for the extension.

Keep the `extensionID` stable across releases. Declare indispensable services in `RoonExtension.requiredServices`. Check `RoonCore.providedServices` after registration to find the optional services available on that server. Transport is required by default. Browse, image, and audio input are optional by default.

## Zone lookups

While a `subscribeZones()` stream is active, `zone(withID:)`, `zone(containingOutputID:)`, and `zone(matching:)` read its live zone cache. Lookups return `nil` until the initial snapshot arrives and after the active subscriptions end. Call `getZones()` when you only need a fresh one-time list.

## Playback queue

`subscribeQueue` delivers an initial snapshot and subsequent insert and remove operations. `RoonQueueSnapshot` applies them in order using the indices supplied by Roon. Cancel the task consuming the stream to unsubscribe. To play from a selected entry, pass its `id` to `playFromHere` with the same zone. [Roon Labs queue update example](https://github.com/RoonLabs/control4-roon-driver/blob/main/roon_core_driver/core_driver.lua#L455-L496)

```swift
func showQueue(using client: RoonClient, zoneID: String) async throws {
    var queue = RoonQueueSnapshot()
    for try await event in try await client.subscribeQueue(zoneOrOutputID: zoneID, maxItemCount: 50) {
        try queue.apply(event)
        print(queue.items.compactMap { $0.twoLine?.line1 })
    }
}

func playQueuedItem(_ item: RoonQueueItem, using client: RoonClient, zoneID: String) async throws {
    try await client.playFromHere(zoneOrOutputID: zoneID, queueItemID: item.id)
}
```

## Audio input

Roon fetches the media from a URL it can reach. The application opens a session in the zone, retains the opaque `sessionID` from `.sessionBegan`, and supplies the URL, metadata, and supported controls. `beginAudioInputSession` and `playAudioInput` deliver events through the terminal reply. The session stream can also report that the zone has become unavailable. To release the zone, call `endAudioInputSession` with the same client and ID. [Roon Connect Stream Example](https://github.com/RoonLabs/roon-connect-stream-example/blob/master/lib.mjs#L152-L225)

```swift
func startAudioInput(
    using client: RoonClient,
    zoneID: String
) async throws -> (sessionID: RoonAudioInputSessionID, events: RoonAudioInputEvents) {
    let events = try await client.beginAudioInputSession(zoneID: zoneID, displayName: "Live stream")
    for try await event in events {
        if event.kind == .sessionBegan, let sessionID = event.sessionID {
            return (sessionID, events)
        }
        if event.isComplete {
            throw RoonClientError.serviceResponse(event.kind.rawValue)
        }
    }
    try Task.checkCancellation()
    throw RoonClientError.disconnected
}

func playAudioInput(
    using client: RoonClient, sessionID: RoonAudioInputSessionID, mediaURL: URL
) async throws {
    let info = RoonAudioInputTrackInfo(
        isSeekAllowed: false,
        oneLine: RoonDisplayLines(line1: "Live stream")
    )
    let events = try await client.playAudioInput(sessionID: sessionID, mediaURL: mediaURL, info: info)
    for try await event in events {
        print(event.kind.rawValue, event.seekPositionMilliseconds as Any)
    }
}

func stopAudioInput(using client: RoonClient, sessionID: RoonAudioInputSessionID) async throws {
    let reply = try await client.endAudioInputSession(sessionID: sessionID)
    print(reply.kind.rawValue)
}
```

Keep the session ID until you end the session, even if the observation task is canceled. The API preserves additional option fields and unknown reply names, as the JavaScript SDK does. An extension dedicated to audio input can add `RoonAudioInput.serviceName` to its required services.

## Extension status and settings

Instantiate your providers before connecting and pass them to `RoonClient` or `RoonExtensionHost` through `providedServices`. Roon displays the extension’s status and renders its settings screen from `RoonSettingsForm`.

```swift
func makeSettingsService() -> RoonSettingsService {
    let form = RoonSettingsForm(
        values: ["name": .string("Listening room")],
        layout: [.init(.string, title: "Device name", setting: "name")]
    )
    return RoonSettingsService(initialSettings: form, validate: { values, current in
        var result = current
        result.values = values
        let isValid: Bool
        if case let .string(name)? = values["name"] {
            isValid = !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } else {
            isValid = false
        }
        result.hasError = !isValid
        if let index = result.layout.firstIndex(where: { $0.setting == "name" }) {
            result.layout[index].error = isValid ? nil : "Enter a device name."
        }
        return result
    })
}

func makeStatusService() async -> RoonStatusService {
    let status = RoonStatusService()
    await status.setStatus("Ready", isError: false)
    return status
}
```

Roon also invokes `validate` on drafts. Use `onSave` to persist a validated form on a committed save and `onButton` to handle a button action. `updateSettings` and `setStatus` publish changes to subscribers. The `getSettings` callback can compute the current form. For custom reply names or Core-specific saves, use the initializer with `saveSettings` and `buttonPressed` handlers.

### Persistent configuration

Use `RoonConfigurationStore` for extension-specific values such as settings saved by `onSave`. Share one store per file. `load` returns the value for a key or `nil` if it is absent. `save` updates a key and `remove` deletes it.

```swift
func rememberZone(_ zoneID: String, in store: RoonConfigurationStore) async throws {
    try await store.save(.string(zoneID), for: "zone")
}

func savedZone(in store: RoonConfigurationStore) async throws -> String? {
    guard case let .string(zoneID)? = try await store.load("zone") else { return nil }
    return zoneID
}

func forgetZone(in store: RoonConfigurationStore) async throws {
    try await store.remove("zone")
}
```

## Hardware controls

Create a provider for each kind of control. Register each device with a stable key and forward incoming commands to your hardware driver. Publish readings confirmed by the hardware through the handle returned by `registerDevice`. Call `destroy()` to remove a device.

```swift
func registerAmplifier(
    volume: RoonVolumeControlService,
    source: RoonSourceControlService,
    applyVolume: @escaping @Sendable (RoonVolumeControlCommand) async throws -> Void,
    applySource: @escaping @Sendable (RoonSourceControlCommand) async throws -> Void
) async throws -> (RoonControlDevice<RoonVolumeControlState>, RoonControlDevice<RoonSourceControlState>) {
    let volumeDevice = try await volume.registerDevice(
        .init(controlKey: "amp", displayName: "Amplifier", volumeType: .decibels,
              min: -80, max: 0, value: -45, step: 0.5, isMuted: false)
    ) { command, _ in
        try await applyVolume(command)
        return RoonResponse(name: "Success")
    }
    do {
        let sourceDevice = try await source.registerDevice(
            .init(controlKey: "amp", displayName: "Amplifier", supportsStandby: true)
        ) { command, _ in
            try await applySource(command)
            return RoonResponse(name: "Success")
        }
        return (volumeDevice, sourceDevice)
    } catch {
        try? await volumeDevice.destroy()
        throw error
    }
}

func updateAmplifierVolume(_ device: RoonControlDevice<RoonVolumeControlState>, measured: Double) async throws {
    try await device.updateState { $0.value = measured }
}
```

## Custom services

Implement `RoonServiceProvider` to expose an additional service. Declare the service name and its subscription methods, then return an individual reply or a stream of replies. Each request identifies its originating Core and connection. The client handles registration, MOO replies, and subscription cleanup when the Core unsubscribes or the WebSocket closes.

For outbound service calls, `request` returns the terminal reply and `requestStream` also delivers intermediate replies. `subscribe` manages subscription keys and unsubscribe requests. Use `RoonJSONValue` to represent extension-specific options and values.
