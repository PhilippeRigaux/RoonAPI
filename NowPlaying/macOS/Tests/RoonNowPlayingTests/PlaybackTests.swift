import Foundation
import Testing
@testable import RoonNowPlaying

@Test func pauseOnlyHidesAfterTenContinuousSeconds() {
    var visibility = PlaybackVisibility()
    let start = ContinuousClock.now
    visibility.update(.paused, now: start)
    #expect(!visibility.isVisible)
    visibility.update(.playing, now: start)
    visibility.update(.paused, now: start + .seconds(1))
    #expect(visibility.deadline == start + .seconds(11))
    visibility.update(.paused, now: start + .seconds(9))
    visibility.expire(at: start + .seconds(10))
    #expect(visibility.isVisible)
    visibility.expire(at: start + .seconds(11))
    #expect(!visibility.isVisible)
    visibility.update(.paused, now: start + .seconds(15))
    #expect(visibility.deadline == nil)
}

@Test func resumingCancelsTheDeadlineAndStoppingHidesImmediately() {
    var visibility = PlaybackVisibility()
    let start = ContinuousClock.now
    visibility.update(.playing, now: start)
    visibility.update(.paused, now: start)
    visibility.update(.playing, now: start + .seconds(9))
    visibility.expire(at: start + .seconds(12))
    #expect(visibility.isVisible)
    #expect(visibility.deadline == nil)
    visibility.update(.loading, now: start + .seconds(12))
    #expect(visibility.isVisible)
    visibility.update(.stopped, now: start + .seconds(13))
    #expect(!visibility.isVisible)
}

@Test func playheadIsClampedAndPausedTimeDoesNotAdvance() {
    let now = Date()
    var track = PlaybackTrack(duration: 42, playing: true, anchorPosition: 40, positionDate: now)
    #expect(track.position(at: now.addingTimeInterval(1)) == 41)
    #expect(track.position(at: now.addingTimeInterval(20)) == 42)
    track.playing = false
    #expect(track.position(at: now.addingTimeInterval(20)) == 40)
    track.anchorPosition = nil
    #expect(track.position(at: now) == nil)
}
