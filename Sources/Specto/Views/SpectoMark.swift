import AppKit
import SwiftUI

// MARK: - SpectoMark

/// Specto's mark, as on its icon: three straight lines across the square
/// that meet in a filled play triangle. Drawn in the current foreground
/// style, for places that need the brand in one color (an empty artwork
/// slot); where the full-color icon fits, use ``SpectoAppIcon``.
struct SpectoMark: View {
    let size: CGFloat

    var body: some View {
        Canvas { context, canvasSize in
            let geometry = Self.geometry(in: canvasSize.width)
            context.fill(geometry.triangle, with: .foreground)
            for line in geometry.lines {
                context.stroke(line, with: .foreground, lineWidth: geometry.lineWidth)
            }
        }
        .frame(width: self.size, height: self.size)
        .accessibilityHidden(true)
    }

    struct Geometry {
        let triangle: Path
        let lines: [Path]
        let lineWidth: CGFloat
    }

    /// The icon's proportions: an equilateral triangle 0.437 of the square,
    /// its box optically centred (a twelfth of its width right of centre),
    /// and lines a little bolder than the icon's so they hold up when small.
    static func geometry(in side: CGFloat) -> Geometry {
        let triangleSide = side * 0.437
        let height = triangleSide * sqrt(3) / 2
        let x0 = side / 2 - height / 2 + height / 12
        let top = CGPoint(x: x0, y: side / 2 - triangleSide / 2)
        let bottom = CGPoint(x: x0, y: side / 2 + triangleSide / 2)
        let tip = CGPoint(x: x0 + height, y: side / 2)

        var triangle = Path()
        triangle.move(to: top)
        triangle.addLine(to: tip)
        triangle.addLine(to: bottom)
        triangle.closeSubpath()

        func line(through a: CGPoint, _ b: CGPoint) -> Path {
            func y(atX x: CGFloat) -> CGFloat {
                a.y + (b.y - a.y) * (x - a.x) / (b.x - a.x)
            }
            var path = Path()
            path.move(to: CGPoint(x: 0, y: y(atX: 0)))
            path.addLine(to: CGPoint(x: side, y: y(atX: side)))
            return path
        }
        var vertical = Path()
        vertical.move(to: CGPoint(x: x0, y: 0))
        vertical.addLine(to: CGPoint(x: x0, y: side))

        return Geometry(
            triangle: triangle,
            lines: [vertical, line(through: top, tip), line(through: bottom, tip)],
            lineWidth: max(1, side * 0.03)
        )
    }
}

// MARK: - SpectoAppIcon

/// The app's own icon, as the system draws it (light, dark, or tinted, as
/// the user's icon style asks).
struct SpectoAppIcon: View {
    let size: CGFloat

    var body: some View {
        Image(nsImage: NSApplication.shared.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .frame(width: self.size, height: self.size)
            .accessibilityHidden(true)
    }
}

#Preview {
    HStack(spacing: 24) {
        SpectoMark(size: 18)
        SpectoMark(size: 64)
            .foregroundStyle(.tint)
        SpectoAppIcon(size: 96)
    }
    .padding()
}
