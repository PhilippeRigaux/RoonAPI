import Foundation

struct DemoAudioSource {
    let id: Int
    var title: String
    var info: DemoCore.Object
}

struct DemoAudioSession {
    let id: Int
    let openingID: Int
    let zoneID: String
    var current: DemoAudioSource?
    var next: DemoAudioSource?
    var controls: DemoCore.Object = [:]
}

extension DemoCore {
    func activeInput(in index: Int) -> DemoAudioSession? {
        audioSessions.values.first { $0.zoneID == zones[index].id && $0.current != nil }
    }

    func nextAudio(_ session: DemoAudioSession, in index: Int) {
        guard let next = session.next else { return }
        if let current = session.current { reply(current.id, "EndedNaturally", ["session_id": session.id]) }
        audioSessions[session.id]?.current = next
        audioSessions[session.id]?.next = nil
        zones[index].position = 0
        zones[index].state = "playing"
        reply(next.id, "Playing", ["session_id": session.id], ongoing: true)
    }

    func releaseAudio(zoneID: String, reason: String) {
        guard let session = audioSessions.values.first(where: { $0.zoneID == zoneID }) else { return }
        audioSessions.removeValue(forKey: session.id)
        if let play = session.current { reply(play.id, "StoppedUser", ["session_id": session.id]) }
        if let next = session.next { reply(next.id, "Cleared", ["session_id": session.id]) }
        reply(session.openingID, reason, ["session_id": session.id])
    }

    func audio(_ method: String, _ id: Int, _ args: Object) {
        if method == "begin_session" {
            guard let index = zoneIndex(args["zone_id"]) else { reply(id, "ZoneNotFound"); return }
            let zone = zones[index].id
            releaseAudio(zoneID: zone, reason: "SessionEnded")
            let sessionID = nextAudioID
            nextAudioID += 1
            audioSessions[sessionID] = DemoAudioSession(id: sessionID, openingID: id, zoneID: zone)
            reply(id, "SessionBegan", ["session_id": sessionID], ongoing: true)
            return
        }
        guard let sessionID = args["session_id"] as? Int, var session = audioSessions[sessionID],
              let index = zoneIndex(session.zoneID) else { reply(id, "ZoneLost"); return }
        let next = args["slot"] as? String == "next"
        switch method {
        case "end_session":
            releaseAudio(zoneID: session.zoneID, reason: "SessionEnded")
            zones[index].state = "stopped"
            zones[index].position = 0
            reply(id, "Success")
        case "play":
            guard let url = args["media_url"] as? String, !url.isEmpty else { reply(id, "MediaError"); return }
            let source = DemoAudioSource(id: id, title: "Audio input", info: args["info"] as? Object ?? [:])
            if let old = next ? session.next : session.current { reply(old.id, next ? "Cleared" : "StoppedUser") }
            if next { session.next = source } else {
                session.current = source
                zones[index].state = "playing"
                zones[index].position = 0
            }
            audioSessions[sessionID] = session
            reply(id, next ? "Queued" : "Playing", ["session_id": sessionID], ongoing: true)
        case "clear":
            if next || args["slot"] == nil {
                if let old = session.next { reply(old.id, "Cleared", ["session_id": sessionID]) }
                session.next = nil
            }
            if !next {
                if let old = session.current { reply(old.id, "Cleared", ["session_id": sessionID]) }
                session.current = nil
                zones[index].state = "stopped"
                zones[index].position = 0
            }
            audioSessions[sessionID] = session
            reply(id, "Cleared")
        case "update_track_info":
            let info = args["info"] as? Object ?? [:]
            if next { session.next?.info = info } else { session.current?.info = info }
            audioSessions[sessionID] = session
            reply(id, "TrackInfoUpdated")
        case "update_transport_controls":
            session.controls = args["controls"] as? Object ?? [:]
            audioSessions[sessionID] = session
            reply(id, "ControlsUpdated")
        default: reply(id, "InvalidRequest"); return
        }
        publishState()
    }
}
