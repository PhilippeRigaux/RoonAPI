import AppKit
import SwiftUI

struct NowPlayingLayout {
    let isPortrait: Bool
    let artworkSide: CGFloat
    let padding: CGFloat
    let titleSize: CGFloat
    let subtitleSize: CGFloat
    let timeSize: CGFloat

    init(size: CGSize) {
        isPortrait = size.height >= size.width
        if isPortrait {
            // Reserve a fifth of the display for the text, even on a nearly square screen.
            artworkSide = min(size.width, size.height * 0.8)
            padding = artworkSide * 0.05
        } else {
            artworkSide = min(size.height, size.width * 0.60)
            padding = min(artworkSide * 0.06, (size.width - artworkSide) * 0.10)
        }
        titleSize = artworkSide * 0.0625
        subtitleSize = artworkSide * 0.030
        timeSize = artworkSide * 0.022
    }
}

struct NowPlayingView: View {
    @ObservedObject var model: PlaybackModel

    var body: some View {
        NowPlayingTrackView(track: model.track)
    }
}

struct NowPlayingTrackView: View {
    let track: PlaybackTrack?

    private let background = Color(red: 17 / 255, green: 17 / 255, blue: 17 / 255)
    private let primaryText = Color(red: 245 / 255, green: 244 / 255, blue: 240 / 255)
    private let secondaryText = Color(red: 177 / 255, green: 175 / 255, blue: 170 / 255)

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let layout = NowPlayingLayout(size: size)

            if size.width > 0, size.height > 0 {
                if layout.isPortrait {
                    VStack(spacing: 0) {
                        artwork(side: layout.artworkSide)
                            .frame(maxWidth: .infinity)
                        details(layout, portrait: true, height: size.height - layout.artworkSide)
                    }
                } else {
                    HStack(spacing: 0) {
                        artwork(side: layout.artworkSide)
                            .frame(height: size.height)
                        details(layout, portrait: false, height: size.height)
                    }
                }
            }
        }
        .background(background)
    }

    private func artwork(side: CGFloat) -> some View {
        ZStack {
            Color(red: 0.095, green: 0.095, blue: 0.10)
            if let image = track?.artwork {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .accessibilityLabel("Album artwork")
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: side * 0.15, weight: .light))
                    .foregroundStyle(.white.opacity(0.35))
                    .accessibilityHidden(true)
            }
        }
        .frame(width: side, height: side)
    }

    private func details(_ layout: NowPlayingLayout, portrait: Bool, height: CGFloat) -> some View {
        let margin = layout.padding
        return VStack(alignment: .leading, spacing: 0) {
            if !portrait { Spacer(minLength: 0) }
            VStack(alignment: .leading, spacing: layout.artworkSide * 0.004) {
                Text(track?.title ?? "Waiting for playback")
                    .font(.system(size: layout.titleSize, weight: .bold))
                    .foregroundStyle(primaryText)
                    .lineLimit(portrait ? 1 : 3)
                    .minimumScaleFactor(portrait ? 0.48 : 0.62)
                    .accessibilityAddTraits(.isHeader)
                if let track {
                    let subtitle = [track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " · ")
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: layout.subtitleSize))
                            .foregroundStyle(secondaryText)
                            .lineLimit(portrait ? 1 : 3)
                            .minimumScaleFactor(0.66)
                    }
                }
            }
            if portrait {
                Spacer(minLength: 0)
            } else {
                Spacer(minLength: 0)
                    .frame(height: margin)
            }
            if let track {
                TimelineView(.animation(minimumInterval: 0.25, paused: !track.playing)) { context in
                    progress(layout, position: track.position(at: context.date), duration: track.duration)
                }
            }
            if !portrait { Spacer(minLength: 0) }
        }
        .padding(.horizontal, margin)
        .padding(.top, margin * 0.69)
        .padding(.bottom, margin * 0.64)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: height)
    }

    @ViewBuilder
    private func progress(_ layout: NowPlayingLayout, position: Double?, duration: Double?) -> some View {
        let elapsed = Self.timeLabel(position)
        if let duration, duration.isFinite, duration > 0 {
            HStack(spacing: layout.artworkSide * 0.02) {
                timestamp(elapsed, layout: layout, color: primaryText.opacity(0.9))
                GeometryReader { geometry in
                    let ratio = min(1, max(0, (position ?? 0) / duration))
                    ZStack(alignment: .leading) {
                        Capsule().fill(secondaryText.opacity(0.27))
                        if ratio.isFinite {
                            Capsule().fill(primaryText.opacity(0.87))
                                .frame(width: geometry.size.width * ratio)
                        }
                    }
                }
                .frame(height: max(1, layout.artworkSide * 0.003))
                .accessibilityHidden(true)
                timestamp(Self.timeLabel(duration), layout: layout, color: secondaryText)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Playback position")
            .accessibilityValue("\(elapsed) of \(Self.timeLabel(duration))")
        } else if position != nil {
            timestamp(elapsed, layout: layout, color: secondaryText)
                .accessibilityLabel("Elapsed time \(elapsed)")
        }
    }

    private func timestamp(_ text: String, layout: NowPlayingLayout, color: Color) -> some View {
        Text(text)
            .font(.system(size: layout.timeSize))
            .monospacedDigit()
            .lineLimit(1)
            .foregroundStyle(color)
            .fixedSize(horizontal: true, vertical: false)
    }

    static func timeLabel(_ position: Double?) -> String {
        guard let position, position.isFinite, let seconds = Int(exactly: max(0, position).rounded(.down)) else {
            return "—"
        }
        let hours = seconds / 3600
        let minutes = seconds / 60 % 60
        if hours > 0 {
            return "\(hours)" + String(format: ":%02d:%02d", minutes, seconds % 60)
        }
        return String(format: "%d:%02d", minutes, seconds % 60)
    }
}
