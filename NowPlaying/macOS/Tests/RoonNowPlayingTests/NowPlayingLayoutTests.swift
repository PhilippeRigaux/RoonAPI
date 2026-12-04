import Foundation
import Testing
@testable import RoonNowPlaying

struct NowPlayingLayoutTests {
    @Test
    func portraitMatchesReferenceDimensions() {
        let layout = NowPlayingLayout(size: CGSize(width: 1024, height: 1280))
        #expect(layout.isPortrait)
        #expect(layout.artworkSide == 1024)
        #expect(layout.titleSize == 64)
        #expect(abs(layout.padding - 51.2) < 0.01)
    }

    @Test(arguments: [
        CGSize(width: 1024, height: 1024),
        CGSize(width: 760, height: 810),
        CGSize(width: 384, height: 1080),
        CGSize(width: 512, height: 640)
    ])
    func portraitLeavesRoomForTrackInformation(size: CGSize) {
        let layout = NowPlayingLayout(size: size)
        #expect(layout.isPortrait)
        #expect(layout.artworkSide <= size.width)
        #expect(size.height - layout.artworkSide >= size.height * 0.20 - 0.01)
    }

    @Test(arguments: [
        CGSize(width: 1280, height: 1024),
        CGSize(width: 1920, height: 1080),
        CGSize(width: 2560, height: 720),
        CGSize(width: 640, height: 512)
    ])
    func landscapeLeavesRoomNextToArtwork(size: CGSize) {
        let layout = NowPlayingLayout(size: size)
        #expect(!layout.isPortrait)
        #expect(layout.artworkSide <= size.height)
        #expect(size.width - layout.artworkSide - 2 * layout.padding > 5 * layout.titleSize)
    }

    @Test
    @MainActor
    func formatsElapsedTimeIncludingLongTracksAndUnavailableValues() {
        #expect(NowPlayingTrackView.timeLabel(137.8) == "2:17")
        #expect(NowPlayingTrackView.timeLabel(3661.9) == "1:01:01")
        #expect(NowPlayingTrackView.timeLabel(nil) == "—")
        #expect(NowPlayingTrackView.timeLabel(.infinity) == "—")
    }
}
