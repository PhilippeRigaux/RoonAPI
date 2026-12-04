import Foundation

/// A small, fictional music library shared by browse, transport, artwork and queues.
struct DemoRecord {
    let album: String
    let artist: String
    let track: String
    let genre: String
    let duration: Int
    var cover: String { "art-" + album.lowercased().replacingOccurrences(of: " ", with: "-") }

    static let catalog = [
        DemoRecord(album: "Night Geometry", artist: "Ada Mercer", track: "Parallel Lines", genre: "Jazz", duration: 276),
        DemoRecord(album: "Tidal Almanac", artist: "North Atlas", track: "Neap Tide", genre: "Ambient", duration: 312),
        DemoRecord(album: "Copper & Glass", artist: "The Arcs", track: "Low Sun", genre: "Electronic", duration: 248),
        DemoRecord(album: "Interval Studies", artist: "Mira Bell", track: "Nocturne in Blue", genre: "Classical", duration: 204),
        DemoRecord(album: "Transit Notes", artist: "Ada Mercer", track: "Eastbound", genre: "Jazz", duration: 257),
        DemoRecord(album: "Violet Hours", artist: "Still Field", track: "Afterimage", genre: "Ambient", duration: 301),
        DemoRecord(album: "Shortwave", artist: "The Arcs", track: "Night Receiver", genre: "Electronic", duration: 212),
        DemoRecord(album: "Paper Lanterns", artist: "Fern Quartet", track: "On the Terrace", genre: "Jazz", duration: 219),
        DemoRecord(album: "Northern Rooms", artist: "North Atlas", track: "Oblique Light", genre: "Ambient", duration: 286),
        DemoRecord(album: "Resonance", artist: "Mira Bell", track: "Passing Tone", genre: "Classical", duration: 180),
        DemoRecord(album: "Signal Garden", artist: "Still Field", track: "Open Circuit", genre: "Electronic", duration: 233),
        DemoRecord(album: "Velvet Coast", artist: "Fern Quartet", track: "Soft Landing", genre: "Jazz", duration: 264)
    ]
}

enum DemoShelf: Equatable {
    case root(String), collection(String, [Int]), album(Int), actions(Int), results(String)
}

extension DemoCore {
    func browse(_ method: String, _ id: Int, _ args: Object) {
        let hierarchy = args["hierarchy"] as? String ?? "browse"
        let session = hierarchy + "|" + (args["multi_session_key"] as? String ?? "main")
        var stack = stacks[session] ?? [.root(hierarchy)]
        if args["pop_all"] as? Bool == true { stack = [.root(hierarchy)] }
        if let n = args["pop_levels"] as? Int { stack.removeLast(min(max(n, 0), stack.count - 1)) }
        if method == "browse" {
            if let key = args["item_key"] as? String {
                guard let current = stack.last, rows(current).contains(where: { $0["item_key"] as? String == key }) else {
                    reply(id, "InvalidItemKey"); return
                }
                let parts = key.split(separator: "-")
                if key == "q" {
                    stack.append(.results(args["input"] as? String ?? ""))
                } else if key.hasPrefix("h-") {
                    stack.append(.root(String(key.dropFirst(2))))
                } else if parts.count == 2, let index = Int(parts[1]), DemoRecord.catalog.indices.contains(index) {
                    let record = DemoRecord.catalog[index]
                    switch parts[0] {
                    case "b": stack.append(.album(index))
                    case "s": stack.append(.actions(index))
                    case "p", "a":
                        guard let z = zoneIndex(args["zone_or_output_id"]) else { reply(id, "ZoneNotFound"); return }
                        nextQueueID += 1
                        let item = DemoQueueEntry(id: nextQueueID, record: index)
                        let play = parts[0] == "p"
                        if play {
                            releaseAudio(zoneID: zones[z].id, reason: "SessionEnded")
                            zones[z].queue.insert(item, at: 0)
                            zones[z].position = 0
                            zones[z].state = "playing"
                        } else { zones[z].queue.append(item) }
                        reply(id, "Success", ["action": "message", "message": play ? "Playing \(record.track)" : "Added to queue", "is_error": false])
                        publishState()
                        return
                    case "r", "c":
                        stack.append(.collection(record.artist, DemoRecord.catalog.indices.filter { DemoRecord.catalog[$0].artist == record.artist }))
                    case "g":
                        stack.append(.collection(record.genre, DemoRecord.catalog.indices.filter { DemoRecord.catalog[$0].genre == record.genre }))
                    case "l":
                        stack.append(.collection("Late Night", Array(DemoRecord.catalog.indices.filter { $0.isMultiple(of: 2) })))
                    default: reply(id, "InvalidItemKey"); return
                    }
                } else { reply(id, "InvalidItemKey"); return }
            }
            stacks[session] = stack
            let level = stack.count - 1
            reply(id, "Success", ["action": "list", "list": list(stack[level], level)])
        } else if method == "load" {
            let level = args["level"] as? Int ?? stack.count - 1
            guard stack.indices.contains(level) else { reply(id, "InvalidLevel"); return }
            let items = rows(stack[level])
            let offset = min(max(args["offset"] as? Int ?? 0, 0), items.count)
            let count = max(0, args["count"] as? Int ?? 100)
            reply(id, "Success", ["offset": offset, "list": list(stack[level], level), "items": Array(items.dropFirst(offset).prefix(count))])
        } else { reply(id, "InvalidRequest") }
    }

    private func list(_ page: DemoShelf, _ level: Int) -> Object {
        let title: String
        switch page {
        case .root(let hierarchy): title = hierarchy == "browse" ? "Studio Library" : hierarchy.replacingOccurrences(of: "_", with: " ").capitalized
        case let .collection(name, _): title = name
        case .album(let index): title = DemoRecord.catalog[index].album
        case .actions(let index): title = DemoRecord.catalog[index].track
        case .results(let search): title = "Results for “\(search)”"
        }
        var result: Object = ["title": title, "level": level, "count": rows(page).count, "display_offset": 0]
        if case .actions = page { result["hint"] = "action_list" }
        return result
    }

    private func rows(_ page: DemoShelf) -> [Object] {
        let catalog = DemoRecord.catalog
        func albums(_ indices: [Int]) -> [Object] {
            indices.map { i in ["item_key": "b-\(i)", "title": catalog[i].album, "subtitle": catalog[i].artist,
                                "image_key": catalog[i].cover, "hint": "list"] }
        }
        let query: Object = ["item_key": "q", "title": "Search the library", "hint": "list",
                             "input_prompt": ["prompt": "Album, artist or track", "action": "Search", "is_password": false]]
        switch page {
        case .root(let category):
            switch category {
            case "browse": return albums(Array(catalog.indices)) + [query]
            case "albums": return albums(Array(catalog.indices))
            case "search": return [query]
            case "artists", "composers", "genres":
                var seen: Set<String> = []
                return catalog.indices.compactMap { i in
                    let name = category == "genres" ? catalog[i].genre : catalog[i].artist
                    guard seen.insert(name).inserted else { return nil }
                    let prefix = category == "genres" ? "g" : category == "artists" ? "r" : "c"
                    return ["item_key": "\(prefix)-\(i)", "title": name, "image_key": catalog[i].cover, "hint": "list"]
                }
            case "playlists": return [["item_key": "l-0", "title": "Late Night", "subtitle": "Studio playlist", "hint": "list", "image_key": catalog[0].cover]]
            case "internet_radio": return [["item_key": "s-1", "title": "Coast FM", "subtitle": "Demo station", "hint": "action_list"]]
            case "settings": return [["title": "Studio Demo Server", "subtitle": "Explore extension settings in Extension", "hint": "header"]]
            default: return []
            }
        case .collection(_, let indexes): return albums(indexes)
        case .album(let i):
            return [["item_key": "s-\(i)", "title": catalog[i].track, "subtitle": catalog[i].artist,
                     "image_key": catalog[i].cover, "hint": "action_list"]]
        case .actions(let i):
            return [["item_key": "p-\(i)", "title": "Play Now", "hint": "action"],
                    ["item_key": "a-\(i)", "title": "Add to Queue", "hint": "action"]]
        case .results(let query):
            return albums(catalog.indices.filter { [catalog[$0].album, catalog[$0].artist, catalog[$0].track].joined(separator: " ").localizedCaseInsensitiveContains(query) })
        }
    }
}
