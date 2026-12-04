import Foundation

struct DemoQueueEntry: Equatable {
    let id: Int
    let record: Int
}

struct DemoZone {
    let id: String
    var name: String
    var outputIDs: [String]
    var queue: [DemoQueueEntry]
    var history: [DemoQueueEntry] = []
    var state = "paused"
    var position = 0.0
    var shuffle = false
    var loop = "disabled"
    var radio = false
}

struct DemoOutput {
    let id: String
    let name: String
    var volume = -32.0
    var muted = false
    var standby = false
}

struct DemoSubscription {
    let method: String
    let key: Int
    let zoneID: String?
    let limit: Int
    var queue: [DemoQueueEntry]
}

extension DemoCore {
    func zoneIndex(_ target: Any?) -> Int? {
        guard let id = target as? String else { return nil }
        return zones.firstIndex { $0.id == id || $0.outputIDs.contains(id) }
    }

    private func outputJSON(_ output: DemoOutput) -> Object {
        let zone = zones.first { $0.outputIDs.contains(output.id) }
        return ["output_id": output.id, "zone_id": zone?.id ?? "", "display_name": output.name,
                "state": zone?.state ?? "stopped",
                "can_group_with_output_ids": outputs.filter { $0.id != output.id }.map(\.id),
                "source_controls": [["control_key": "power", "display_name": "Amplifier",
                                     "supports_standby": true, "status": output.standby ? "standby" : "selected"]],
                "volume": ["type": "db", "min": -80, "max": 0, "value": output.volume,
                           "step": 0.5, "is_muted": output.muted, "soft_limit": 0]]
    }

    func trackJSON(_ entry: DemoQueueEntry) -> Object {
        let record = DemoRecord.catalog[entry.record]
        return ["queue_item_id": entry.id, "length": record.duration, "image_key": record.cover,
                "one_line": ["line1": record.track + " · " + record.artist],
                "two_line": ["line1": record.track, "line2": record.artist],
                "three_line": ["line1": record.track, "line2": record.artist, "line3": record.album]]
    }

    private func zoneJSON(_ zone: DemoZone) -> Object {
        let session = audioSessions.values.first { $0.zoneID == zone.id && $0.current != nil }
        let current = zone.queue.first
        var now = current.map(trackJSON)
        if let source = session?.current {
            now = source.info
            if now?["one_line"] == nil { now?["one_line"] = ["line1": source.title] }
            if now?["two_line"] == nil { now?["two_line"] = ["line1": source.title, "line2": "Audio input"] }
            if now?["three_line"] == nil { now?["three_line"] = ["line1": source.title, "line2": "Audio input"] }
        }
        now?["seek_position"] = zone.position
        var result: Object = ["zone_id": zone.id, "display_name": zone.name, "state": zone.state,
            "outputs": outputs.filter { zone.outputIDs.contains($0.id) }.map(outputJSON),
            "is_previous_allowed": session.map { $0.controls["is_previous_allowed"] as? Bool ?? false } ?? (current != nil),
            "is_next_allowed": session.map { ($0.controls["is_next_allowed"] as? Bool ?? false) || $0.next != nil } ?? (zone.queue.count > 1),
            "is_play_allowed": now != nil, "is_pause_allowed": session?.current?.info["is_pause_allowed"] as? Bool ?? (now != nil),
            "is_seek_allowed": session.map { $0.current?.info["is_seek_allowed"] as? Bool ?? false } ?? (current != nil),
            "seek_position": zone.position, "queue_items_remaining": zone.queue.count,
            "queue_time_remaining": remaining(zone),
            "settings": ["shuffle": zone.shuffle, "auto_radio": zone.radio, "loop": zone.loop]]
        if let now { result["now_playing"] = now }
        return result
    }

    private func remaining(_ zone: DemoZone) -> Double {
        max(0, Double(zone.queue.reduce(0) { $0 + DemoRecord.catalog[$1.record].duration }) - zone.position)
    }

    func publishState() {
        for (requestID, subscription) in subscriptions {
            switch subscription.method {
            case "subscribe_zones":
                let known = publishedZones[requestID] ?? []
                let ids = Set(zones.map(\.id))
                var change: Object = ["zones_changed": zones.filter { known.contains($0.id) }.map(zoneJSON)]
                let added = zones.filter { !known.contains($0.id) }
                if !added.isEmpty { change["zones_added"] = added.map(zoneJSON) }
                let removed = known.subtracting(ids)
                if !removed.isEmpty { change["zones_removed"] = removed.sorted() }
                publishedZones[requestID] = ids
                reply(requestID, "Changed", change, ongoing: true)
            case "subscribe_outputs":
                reply(requestID, "Changed", ["outputs_changed": outputs.map(outputJSON)], ongoing: true)
            case "subscribe_queue":
                guard let zone = zones.first(where: { $0.id == subscription.zoneID }) else {
                    subscriptions[requestID] = nil
                    reply(requestID, "Unsubscribed")
                    continue
                }
                let window = Array(zone.queue.prefix(subscription.limit))
                guard window != subscription.queue else { continue }
                var changes: [Object] = []
                if !subscription.queue.isEmpty {
                    changes.append(["operation": "remove", "index": 0, "count": subscription.queue.count])
                }
                if !window.isEmpty {
                    changes.append(["operation": "insert", "index": 0, "items": window.map(trackJSON)])
                }
                subscriptions[requestID]?.queue = window
                reply(requestID, "Changed", ["changes": changes], ongoing: true)
            default: break
            }
        }
    }

    func transport(_ method: String, _ id: Int, _ args: Object) {
        if method.hasPrefix("unsubscribe_") {
            let subscribe = String(method.dropFirst(2))
            if let key = args["subscription_key"] as? Int,
               let original = subscriptions.first(where: { $0.value.key == key && $0.value.method == subscribe })?.key {
                subscriptions[original] = nil
                publishedZones[original] = nil
                reply(original, "Unsubscribed")
            }
            reply(id, "Unsubscribed")
            return
        }
        if method.hasPrefix("subscribe_") {
            guard let key = args["subscription_key"] as? Int else { reply(id, "InvalidRequest"); return }
            let zone = zoneIndex(args["zone_or_output_id"]).map { zones[$0] }
            let limit = max(0, args["max_item_count"] as? Int ?? 50)
            let queue = Array((zone?.queue ?? []).prefix(limit))
            let snapshot: Object
            switch method {
            case "subscribe_queue":
                guard zone != nil else { reply(id, "ZoneNotFound"); return }
                snapshot = ["items": queue.map(trackJSON)]
            case "subscribe_outputs": snapshot = ["outputs": outputs.map(outputJSON)]
            case "subscribe_zones":
                publishedZones[id] = Set(zones.map(\.id))
                snapshot = ["zones": zones.map(zoneJSON)]
            default: reply(id, "InvalidRequest"); return
            }
            subscriptions[id] = DemoSubscription(method: method, key: key, zoneID: zone?.id, limit: limit, queue: queue)
            reply(id, "Subscribed", snapshot, ongoing: true)
            return
        }
        switch method {
        case "get_zones": reply(id, "Success", ["zones": zones.map(zoneJSON)]); return
        case "get_outputs": reply(id, "Success", ["outputs": outputs.map(outputJSON)]); return
        case "pause_all":
            for i in zones.indices { setPlayback(i, "paused") }
        case "mute_all":
            for i in outputs.indices { outputs[i].muted = args["how"] as? String == "mute" }
        case "group_outputs", "ungroup_outputs":
            guard let ids = args["output_ids"] as? [String], !ids.isEmpty, Set(ids).count == ids.count,
                  ids.allSatisfy({ target in outputs.contains { $0.id == target } }) else { reply(id, "InvalidRequest"); return }
            if method == "group_outputs" { group(ids) } else { ungroup(ids) }
        case "transfer_zone":
            guard let from = zoneIndex(args["from_zone_or_output_id"]), let to = zoneIndex(args["to_zone_or_output_id"]),
                  from != to else { reply(id, "InvalidRequest"); return }
            guard !audioSessions.values.contains(where: { $0.zoneID == zones[from].id || $0.zoneID == zones[to].id }) else {
                reply(id, "ZoneBusy"); return
            }
            zones[to].queue = zones[from].queue
            zones[to].position = zones[from].position
            zones[to].state = zones[from].state
            zones[from].state = "stopped"
            zones[from].position = 0
            zones[from].queue.removeAll()
        case "mute", "change_volume", "standby", "toggle_standby", "convenience_switch":
            guard let index = outputs.firstIndex(where: { $0.id == args["output_id"] as? String }) else {
                reply(id, "OutputNotFound"); return
            }
            switch method {
            case "mute": outputs[index].muted = args["how"] as? String == "mute"
            case "standby": outputs[index].standby = true
            case "toggle_standby": outputs[index].standby.toggle()
            case "convenience_switch": outputs[index].standby = false
            default:
                guard let value = args["value"] as? Double else { reply(id, "InvalidRequest"); return }
                let how = args["how"] as? String
                let newValue = how == "absolute" ? value : outputs[index].volume + value * (how == "relative_step" ? 0.5 : 1)
                outputs[index].volume = min(0, max(-80, newValue))
            }
        default:
            guard let i = zoneIndex(args["zone_or_output_id"]) else { reply(id, "ZoneNotFound"); return }
            switch method {
            case "control":
                switch args["control"] as? String {
                case "play": setPlayback(i, "playing")
                case "pause": setPlayback(i, "paused")
                case "playpause": setPlayback(i, zones[i].state == "playing" ? "paused" : "playing")
                case "stop": setPlayback(i, "stopped")
                case "next":
                    if let session = activeInput(in: i) {
                        if session.next != nil { nextAudio(session, in: i) }
                        else { reply(session.openingID, "Next", ["session_id": session.id], ongoing: true) }
                    } else { advance(i) }
                case "previous":
                    if let session = activeInput(in: i) {
                        reply(session.openingID, "Previous", ["session_id": session.id], ongoing: true)
                    } else if let prior = zones[i].history.popLast() { zones[i].queue.insert(prior, at: 0) }
                    zones[i].position = 0
                default: reply(id, "InvalidRequest"); return
                }
            case "seek":
                guard let seconds = args["seconds"] as? Double else { reply(id, "InvalidRequest"); return }
                let position = (args["how"] as? String == "relative" ? zones[i].position : 0) + seconds
                if let input = activeInput(in: i) {
                    guard input.current?.info["is_seek_allowed"] as? Bool == true else { reply(id, "NotAllowed"); return }
                    zones[i].position = max(0, position)
                } else if let track = zones[i].queue.first {
                    zones[i].position = max(0, min(Double(DemoRecord.catalog[track.record].duration), position))
                } else { reply(id, "NotAllowed"); return }
            case "change_settings":
                if let shuffle = args["shuffle"] as? Bool { zones[i].shuffle = shuffle }
                if let radio = args["auto_radio"] as? Bool { zones[i].radio = radio }
                if let loop = args["loop"] as? String {
                    let modes = ["disabled", "loop", "loop_one"]
                    let next = ((modes.firstIndex(of: zones[i].loop) ?? 0) + 1) % modes.count
                    zones[i].loop = loop == "next" ? modes[next] : loop
                }
            case "play_from_here":
                guard let itemID = args["queue_item_id"] as? Int, let pos = zones[i].queue.firstIndex(where: { $0.id == itemID }) else {
                    reply(id, "NotFound"); return
                }
                zones[i].history += zones[i].queue.prefix(pos)
                zones[i].queue.removeFirst(pos)
                zones[i].position = 0
                setPlayback(i, "playing")
            default: reply(id, "InvalidRequest"); return
            }
        }
        reply(id, "Success")
        publishState()
    }

    private func group(_ ids: [String]) {
        guard let first = zoneIndex(ids[0]) else { return }
        let group = zones[first].id
        for i in zones.indices where zones[i].id != group { zones[i].outputIDs.removeAll { ids.contains($0) } }
        for output in ids where !zones[first].outputIDs.contains(output) { zones[first].outputIDs.append(output) }
        let lost = zones.filter { $0.outputIDs.isEmpty }.map(\.id)
        for id in lost { releaseAudio(zoneID: id, reason: "ZoneLost") }
        zones.removeAll { $0.outputIDs.isEmpty }
    }

    private func ungroup(_ ids: [String]) {
        for outputID in ids {
            guard let i = zoneIndex(outputID), zones[i].outputIDs.count > 1,
                  let output = outputs.first(where: { $0.id == outputID }) else { continue }
            zones[i].outputIDs.removeAll { $0 == outputID }
            let zone = DemoZone(id: "zone-\(nextZoneID)", name: output.name, outputIDs: [outputID], queue: [])
            nextZoneID += 1
            zones.append(zone)
        }
    }

    func setPlayback(_ i: Int, _ state: String) {
        zones[i].state = state
        if state == "stopped" { zones[i].position = 0 }
        if let session = audioSessions.values.first(where: { $0.zoneID == zones[i].id }),
           let play = session.current?.id {
            let status = state == "playing" ? "Playing" : state == "paused" ? "Paused" : "StoppedUser"
            reply(play, status, ["session_id": session.id], ongoing: state != "stopped")
            if state == "stopped" { audioSessions[session.id]?.current = nil }
        }
    }

    private func advance(_ i: Int) {
        guard !zones[i].queue.isEmpty else { return }
        let old = zones[i].queue.removeFirst()
        zones[i].history.append(old)
        if zones[i].loop == "loop" { zones[i].queue.append(old) }
        if zones[i].queue.isEmpty { zones[i].state = "stopped" }
        zones[i].position = 0
    }

    func tick() {
        var changes: [Object] = []
        for i in zones.indices where zones[i].state == "playing" {
            zones[i].position += 1
            if let session = audioSessions.values.first(where: { $0.zoneID == zones[i].id && $0.current != nil }),
               let play = session.current?.id {
                reply(play, "Time", ["session_id": session.id, "seek_position_ms": Int(zones[i].position * 1000)], ongoing: true)
            } else if let track = zones[i].queue.first, zones[i].position >= Double(DemoRecord.catalog[track.record].duration) {
                if zones[i].loop == "loop_one" { zones[i].position = 0 } else { advance(i) }
                publishState()
            }
            changes.append(["zone_id": zones[i].id, "seek_position": zones[i].position, "queue_time_remaining": remaining(zones[i])])
        }
        if !changes.isEmpty {
            for (id, sub) in subscriptions where sub.method == "subscribe_zones" {
                reply(id, "Changed", ["zones_seek_changed": changes], ongoing: true)
            }
        }
    }
}
