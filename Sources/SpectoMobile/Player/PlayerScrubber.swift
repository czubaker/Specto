import AVKit
import SwiftUI

// MARK: - PlayerScrubber

/// The time line of the own player: what has played, what is loaded, where the chapters change
/// and which parts SponsorBlock will skip. Dragging along it moves through the video.
struct PlayerScrubber: View {
    let progress: Double
    let duration: Double
    let buffered: Double
    let chapters: [YouTubeChapter]
    let segments: [SponsorBlockSegment]
    /// The full control (thicker, with a thumb, dragged): the video's controls and Now Playing.
    /// Without it, the thin line that only shows how far a short has played (`ShortProgressLine`).
    let isExpanded: Bool
    /// Where the finger is, in seconds, while it drags.
    @Binding var scrubPosition: Double?
    let onSeek: (Double) -> Void

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let position = self.scrubPosition ?? self.progress
            let fraction = self.fraction(position)
            let barHeight: CGFloat = self.scrubPosition != nil ? 7 : (self.isExpanded ? 4 : 2.5)

            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(.white.opacity(0.28))
                Rectangle()
                    .fill(.white.opacity(0.3))
                    .frame(width: width * self.fraction(self.buffered))
                ForEach(self.fittingSegments) { segment in
                    Rectangle()
                        .fill(segment.category.color)
                        .frame(width: max(2, width * self.fraction(segment.end - segment.start)))
                        .offset(x: width * self.fraction(segment.start))
                }
                Rectangle()
                    .fill(.tint)
                    .frame(width: width * fraction)
                ForEach(self.chapters.dropFirst()) { chapter in
                    Rectangle()
                        .fill(.black.opacity(0.7))
                        .frame(width: 2)
                        .offset(x: width * self.fraction(chapter.startTime) - 1)
                }
            }
            .frame(height: barHeight)
            .clipShape(.capsule)
            .overlay(alignment: .leading) {
                if self.isExpanded {
                    Circle()
                        .fill(.tint)
                        .frame(width: self.scrubPosition != nil ? 18 : 12, height: self.scrubPosition != nil ? 18 : 12)
                        .offset(x: width * fraction - (self.scrubPosition != nil ? 9 : 6))
                }
            }
            .frame(maxHeight: .infinity, alignment: .center)
            .overlay {
                if let scrubPosition = self.scrubPosition {
                    ScrubBubble(seconds: scrubPosition, chapter: self.chapter(at: scrubPosition))
                        .fixedSize()
                        .position(x: min(max(width * fraction, 60), max(width - 60, 60)), y: -18)
                }
            }
            .contentShape(.rect)
            .gesture(self.isExpanded ? self.drag(width: width) : nil)
            .animation(.snappy(duration: 0.15), value: self.scrubPosition != nil)
        }
        .frame(height: self.isExpanded ? 26 : 3)
        .accessibilityRepresentation {
            Slider(
                value: Binding(get: { self.progress }, set: { self.onSeek($0) }),
                in: 0 ... max(self.duration, 1)
            )
            .accessibilityLabel(String(localized: "Playback position"))
        }
    }

    private func drag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard self.duration > 0, width > 0 else { return }
                self.scrubPosition = min(max(value.location.x / width, 0), 1) * self.duration
            }
            .onEnded { _ in
                if let target = self.scrubPosition {
                    self.onSeek(target)
                }
                self.scrubPosition = nil
            }
    }

    private func fraction(_ seconds: Double) -> CGFloat {
        guard self.duration > 0, seconds.isFinite else { return 0 }
        return CGFloat(min(max(seconds / self.duration, 0), 1))
    }

    private var fittingSegments: [SponsorBlockSegment] {
        self.segments.filter { $0.fits(videoDuration: self.duration) }
    }

    private func chapter(at seconds: Double) -> YouTubeChapter? {
        self.chapters.last { $0.startTime <= seconds }
    }
}

// MARK: - ScrubBubble

/// Over the finger while it drags along the time line: the time, and the chapter there.
private struct ScrubBubble: View {
    let seconds: Double
    let chapter: YouTubeChapter?

    var body: some View {
        VStack(spacing: 1) {
            if let chapter {
                Text(chapter.title)
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
                    .frame(maxWidth: 220)
            }
            Text(PlaybackTime.text(self.seconds))
                .font(.footnote.weight(.semibold))
                .monospacedDigit()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.black.opacity(0.75), in: .rect(cornerRadius: 10))
    }
}

// MARK: - PlaybackTime

enum PlaybackTime {
    /// "3:07" or "1:02:45".
    static func text(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let (hours, minutes, secs) = (total / 3600, (total % 3600) / 60, total % 60)
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%d:%02d", minutes, secs)
    }
}

// MARK: - AirPlayButton

/// The system's AirPlay button, which opens its list of speakers and screens.
struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context _: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = UIColor(PackageResourceLookup.defaultBrandAccent)
        view.prioritizesVideoDevices = true
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_: AVRoutePickerView, context _: Context) {}
}
