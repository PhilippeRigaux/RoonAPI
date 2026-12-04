# Roon API Explorer

Roon API Explorer is a SwiftUI app for trying the 11 services in the public Roon extension SDK. The app uses the `RoonAPI` package in both **Demo** and **Live** modes. It requires macOS 13 or later and supports Apple silicon and Intel Macs.

## Open or build the app

Open `dist/Roon API Explorer.app` from Finder, or extract `dist/RoonAPIExplorer-macOS.zip` and open the app inside. The bundle is ad hoc signed for local use. It has no Developer ID signature or notarization.

The app’s **Help** menu includes the **Demo Guide** and **API Reference**.

To rebuild the Universal 2 bundle and zip, run this command from the repository root with Xcode and Swift 6 installed.

```sh
./Demo/macOS/bundle-app.sh
```

To run the demo package tests from the same directory, use `swift test --package-path Demo/macOS`.

## Try the simulated server

1. Open the app. **Connection** starts in **Demo** and connects to the simulated server automatically. Use the window’s zone picker to choose a playback zone.
2. In **Transport**, choose **Refresh Snapshots**, try the playback controls, then choose **Play from Here** in the queue. Compatible zones can be grouped and split again.
3. In **Library**, choose **Albums** in the hierarchy picker, select **Night Geometry**, then select a track. Open the photo button to compare **WebSocket** and **HTTP** artwork delivery. Try **Load More** at the end of the first album page, or switch to **Search** and look for `Ada`.
4. In **Audio Input**, choose **Open Session**. Enter `https://example.invalid/demo.mp3` as the **Media URL**, then press **Play**. Try the metadata and control updates, **Clear Slot**, and **End Session**. The simulator accepts this placeholder without fetching media or producing sound.
5. In **Extension → Simulated Core Requests**, select **Status**, then **Get Status** and **Subscribe**. Publish a new status and see the `Changed` response before clicking **Unsubscribe**. Select **Settings**, **Source**, **Volume**, **Pairing**, or **Ping** to try their respective requests.
6. Open **Activity** to follow MOO request and reply headers, including direction and request IDs. **Connection → Restart demo** resets the simulated Core session. Changes to the virtual amplifier’s settings in Demo mode are kept in memory.

## Connect to a real Roon Server

In **Connection**, set **Environment** to **Live**. If prompted, allow local network access. Select **Find servers** and **Connect** on the server you want, or enter its address and API port under **Direct connection**. **Automatically connect to discovered servers** starts continuous discovery. On the first connection, enable **Roon API Explorer** in **Roon → Settings → Extensions**. The app remembers the server’s authorization and pairing locally.

Choose **Use server** to select a connected Core, or turn on **Follow the server paired in Roon** to follow pairing changes. When you select a zone or output, commands target that selection. **All Zones** commands affect the entire connected server. Opening an Audio Input session can take over playback in the selected zone, and **Media URL** must be reachable by Roon Server. **End Session** releases the audio input. The amplifier shown in **Extension** is a virtual device supplied by the app. Use Roon’s extension settings to send requests to the app’s providers. Amplifier settings saved in Live mode persist across app launches.

## Service coverage

**Extension → Core** requests are sent by the app. **Core → extension** requests are sent by Roon, or by **Simulated Core Requests** in Demo mode. The suffixes below identify the public Roon service versions. [Swift API reference](../../Docs/API.md)

| Service | Protocol methods | Where to try them |
|---|---|---|
| `registry:1` · Extension → Core | `info`, `register` | **Connection** performs both on connect. **Activity** shows the exchange and the `Registered` reply. |
| `ping:1` · Core → extension | `ping` | **Extension → Ping → Ping Extension**. The client also replies automatically when the server sends a ping. |
| `pairing:1` · Core → extension | `get_pairing`, `pair`, `subscribe_pairing`, `unsubscribe_pairing` | **Extension → Pairing** provides **Get Paired Server**, **Pair This Server**, **Subscribe**, and **Unsubscribe** in Demo. Live selection follows the Core paired in Roon. |
| `transport:2` · Extension → Core | `get_zones`, `get_outputs`, `subscribe_zones`, `unsubscribe_zones`, `subscribe_outputs`, `unsubscribe_outputs`, `subscribe_queue`, `unsubscribe_queue` | **Transport → Refresh Snapshots** reads zones and outputs. A connection subscribes to zone changes and switching the active Core ends the previous zone subscription. **Transport** subscribes to outputs and the selected zone’s queue. Use **Reconnect Outputs** or **Reconnect Queue** to cycle a subscription, or leave **Transport** to end both. **Inspect Selection** exercises the client’s zone lookup helpers. |
| `transport:2` · Extension → Core | `control`, `seek`, `play_from_here`, `pause_all`, `mute_all` | **Transport** offers previous, play, pause, play/pause, stop, next, relative and absolute seek, and **Play from Here** on queue items. **All Zones** provides **Pause All**, **Mute All**, and **Unmute All**. |
| `transport:2` · Extension → Core | `change_volume`, `mute`, `standby`, `toggle_standby`, `convenience_switch`, `change_settings`, `group_outputs`, `ungroup_outputs`, `transfer_zone` | **Transport → Output** offers volume, mute, standby, and source switching as supported by the selected output. **Playback Settings** offers shuffle, Roon Radio, and repeat. **Grouping & Transfer** offers **Group**, **Ungroup Zone**, and **Transfer Playback**. |
| `browse:1` · Extension → Core | `browse`, `load` | **Library** exercises hierarchy selection, navigation, search prompts, and album or track actions. **Load More** requests another page. The app submits the item keys returned by Roon. |
| `image:1` · Extension → Core | `get_image`, HTTP `GET /api/image/<image_key>` | The **Library** photo button opens the artwork inspector. Choose **WebSocket** or **HTTP** in both modes. Demo mode handles HTTP artwork within the app. **Copy HTTP URL** is available in Live mode. |
| `audioinput:1` · Extension → Core | `begin_session`, `play`, `clear`, `update_track_info`, `update_transport_controls`, `end_session` | **Audio Input** provides **Open Session**, **Play** or **Load Next**, **Clear Slot**, **Update Track Info**, **Update Controls**, and **End Session**. **Audio Events** shows replies and playback position events. |
| `status:1` · Core → extension | `get_status`, `subscribe_status`, `unsubscribe_status` | **Extension → Status** offers **Get Status**, **Subscribe**, and **Unsubscribe**. **Publish Status** sends a change to subscribers. |
| `settings:1` · Core → extension | `get_settings`, `save_settings`, `button_pressed`, `subscribe_settings`, `unsubscribe_settings` | **Extension → Settings** offers **Get Settings**, **Validate Draft** for a dry run, **Save Settings**, **Press Test Button**, **Subscribe**, and **Unsubscribe**. |
| `sourcecontrol:1` · Core → extension | `get_all`, `standby`, `convenience_switch`, `subscribe_controls`, `unsubscribe_controls` | **Extension → Source** offers **Get Controls**, **Standby**, **Select Source**, **Subscribe**, and **Unsubscribe**. Register or remove the amplifier to see inventory changes. |
| `volumecontrol:1` · Core → extension | `get_all`, `set_volume`, `set_mute`, `subscribe_controls`, `unsubscribe_controls` | **Extension → Volume** offers **Get Controls**, **Set −30 dB**, **Toggle Mute**, **Subscribe**, and **Unsubscribe**. **Publish Feedback** exposes the virtual amplifier’s current volume to its subscribers. |
