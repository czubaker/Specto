import AppKit
import SwiftUI
import Testing
@testable import Specto

// MARK: - YouTubeWatchChannelRowLayoutTests

/// The watch page's channel row: Subscribe at the row's trailing end, lined up
/// with the description below it, and the channel's name giving way first in a
/// narrow window.
@Suite("YouTube watch channel row layout", .serialized)
@MainActor
struct YouTubeWatchChannelRowLayoutTests {
    private static let longName = "A channel whose name is far too long to fit beside Subscribe in a narrow window"
    private static let wide: CGFloat = 900
    private static let narrow: CGFloat = 320

    @Test(
        "Subscribe ends where the description ends, and the name truncates before Subscribe shrinks",
        arguments: [LayoutDirection.leftToRight, .rightToLeft]
    )
    func subscribeAtTrailingEnd(direction: LayoutDirection) throws {
        let wide = try Self.layout(width: Self.wide, direction: direction)
        let narrow = try Self.layout(width: Self.narrow, direction: direction)

        for row in [wide, narrow] {
            // Subscribe's outer edge is the description's; the channel starts
            // at the other edge, with a gap before Subscribe.
            if direction == .leftToRight {
                #expect(abs(row.subscribe.maxX - row.description.maxX) < 0.5)
                #expect(abs(row.channel.minX - row.description.minX) < 0.5)
                #expect(row.channel.maxX <= row.subscribe.minX - 12 + 0.5)
            } else {
                #expect(abs(row.subscribe.minX - row.description.minX) < 0.5)
                #expect(abs(row.channel.maxX - row.description.maxX) < 0.5)
                #expect(row.subscribe.maxX <= row.channel.minX - 12 + 0.5)
            }
            // One line: the avatar's height, not a wrapped name.
            #expect(row.channel.height == 36)
            #expect(row.subscribe.height == 36)

            // On screen, whatever coordinates the frames above use: at the
            // window's right edge, or its left in a right-to-left layout.
            let drawn = try #require(row.drawnSubscribe)
            if direction == .leftToRight {
                #expect(drawn.upperBound > row.width - 2)
                #expect(drawn.lowerBound > row.width / 2)
            } else {
                #expect(drawn.lowerBound < 2)
                #expect(drawn.upperBound < row.width / 2)
            }
        }

        // Wide, the whole name fits and the rest of the row is open space.
        #expect(wide.subscribe.minX - wide.channel.maxX > 100 || wide.channel.minX - wide.subscribe.maxX > 100)
        // Narrow, the name gave way and Subscribe kept its size.
        #expect(narrow.channel.width < wide.channel.width)
        #expect(narrow.subscribe.width == wide.subscribe.width)
    }

    // MARK: - Hosting

    private struct Frames {
        let width: CGFloat
        let channel: CGRect
        let subscribe: CGRect
        let description: CGRect
        /// The columns, in points from the window's left edge, where
        /// Subscribe's red stand-in was drawn.
        let drawnSubscribe: ClosedRange<CGFloat>?
    }

    /// Lays the row out over a stand-in for the description, as the page's
    /// column stacks them, and reads where each part landed in the window.
    private static func layout(width: CGFloat, direction: LayoutDirection) throws -> Frames {
        let probe = FrameProbe()
        let view = Harness(probe: probe, longName: Self.longName)
            .frame(width: width)
            .environment(\.layoutDirection, direction)

        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 200),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let hostingView = NSHostingView(rootView: view)
        window.contentView = hostingView
        hostingView.layoutSubtreeIfNeeded()

        let deadline = Date().addingTimeInterval(10)
        while !probe.isComplete, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        return try Frames(
            width: width,
            channel: #require(probe.frames["channel"]),
            subscribe: #require(probe.frames["subscribe"]),
            description: #require(probe.frames["description"]),
            drawnSubscribe: Self.drawnRedColumns(in: hostingView)
        )
    }

    /// The columns, in points, where the view draws something strongly red.
    /// Nothing else in the harness is red; the exact shade depends on color
    /// management.
    private static func drawnRedColumns(in view: NSView) -> ClosedRange<CGFloat>? {
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        var minX = Int.max
        var maxX = -1
        for y in 0 ..< bitmap.pixelsHigh {
            for x in 0 ..< bitmap.pixelsWide {
                guard let pixel = bitmap.colorAt(x: x, y: y),
                      pixel.alphaComponent > 0.9,
                      pixel.redComponent > 0.7,
                      pixel.greenComponent < 0.4,
                      pixel.blueComponent < 0.4
                else { continue }
                minX = min(minX, x)
                maxX = max(maxX, x)
            }
        }
        guard maxX >= minX else { return nil }
        let scale = CGFloat(bitmap.pixelsWide) / view.bounds.width
        return CGFloat(minX) / scale ... CGFloat(maxX + 1) / scale
    }
}

// MARK: - FrameProbe

@MainActor
private final class FrameProbe {
    var frames: [String: CGRect] = [:]

    var isComplete: Bool {
        self.frames.count == 3
    }
}

// MARK: - Harness

private struct Harness: View {
    let probe: FrameProbe
    let longName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            YouTubeWatchChannelRow {
                YouTubeWatchChannelInfo(
                    channel: YouTubeChannel(channelId: "UCchannelrow", name: self.longName, subscriberCountText: "1.2M subscribers"),
                    showsSubscribers: true
                )
                .probeFrame("channel", into: self.probe)
            } actions: {
                // Subscribe's shape, as the watch page draws it.
                Text(verbatim: "Subscribe")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 16)
                    .frame(height: 36)
                    // Red, to find it on screen.
                    .background(.red)
                    .probeFrame("subscribe", into: self.probe)
            }

            // The description's panel spans the column.
            Color.gray
                .frame(maxWidth: .infinity)
                .frame(height: 60)
                .probeFrame("description", into: self.probe)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

private extension View {
    func probeFrame(_ name: String, into probe: FrameProbe) -> some View {
        self.onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { frame in
            probe.frames[name] = frame
        }
    }
}
