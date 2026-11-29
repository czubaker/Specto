import SwiftUI
import Testing
@testable import Specto

@Suite("CornerRadius", .tags(.model))
struct CornerRadiusTests {
    @Test("The scale grows step by step")
    func scaleIsOrdered() {
        let steps = [CornerRadius.badge, CornerRadius.small, CornerRadius.medium, CornerRadius.large, CornerRadius.panel]
        #expect(steps == steps.sorted())
        #expect(Set(steps).count == steps.count)
    }

    @Test("A nested shape's radius is the outer radius less the inset, never negative")
    func concentricRadius() {
        #expect(CornerRadius.concentric(CornerRadius.large, inset: 8) == 8)
        #expect(CornerRadius.concentric(CornerRadius.medium, inset: 6) == 6)
        #expect(CornerRadius.concentric(CornerRadius.badge, inset: 10) == 0)
    }

    @Test("A video row's highlight is concentric with its thumbnail")
    func videoRowHighlightIsConcentric() {
        #expect(CornerRadius.concentric(CornerRadius.large, inset: CornerRadius.videoRowHighlightInset) == CornerRadius.medium)
    }

    @Test("Rounded shapes draw continuous corners")
    func roundedShapeIsContinuous() {
        let shape: RoundedRectangle = .rounded(CornerRadius.medium)
        #expect(shape.style == .continuous)
        #expect(shape.cornerSize == CGSize(width: CornerRadius.medium, height: CornerRadius.medium))
    }
}
