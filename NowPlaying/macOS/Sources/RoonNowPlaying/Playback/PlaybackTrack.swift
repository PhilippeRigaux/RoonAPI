import AppKit
import RoonAPI

struct PlaybackChoice: Identifiable, Equatable {
    let id: String
    let name: String
}

struct PlaybackTrack {
    var title = ""
    var artist = ""
    var album = ""
    var artwork: NSImage?
    var duration: Double?
    var playing = false
    var anchorPosition: Double?
    var positionDate = Date()

    func position(at date: Date) -> Double? {
        guard let anchorPosition else { return nil }
        let seconds = max(0, anchorPosition + (playing ? max(0, date.timeIntervalSince(positionDate)) : 0))
        return duration.map { min(seconds, $0) } ?? seconds
    }
}

/// A monotonic deadline for one continuous pause. A paused snapshot cannot open the display.
struct PlaybackVisibility {
    private(set) var isVisible = false
    private(set) var deadline: ContinuousClock.Instant?

    mutating func update(_ state: RoonPlaybackState, now: ContinuousClock.Instant) {
        switch state {
        case .playing:
            isVisible = true
            deadline = nil
        case .paused:
            if isVisible && deadline == nil { deadline = now + .seconds(10) }
        case .loading:
            // Brief loading transitions between tracks should not flash the desktop.
            break
        case .stopped, .unknown:
            self = Self()
        }
        expire(at: now)
    }

    mutating func expire(at now: ContinuousClock.Instant) {
        if let deadline, now >= deadline { self = Self() }
    }
}
