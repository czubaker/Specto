import SwiftUI
import UIKit

// MARK: - PlayerBarMarqueeText

/// The player bar's one-line title on the iPad: the Mac's scrolls when it overflows, with Core
/// Animation on an AppKit view (`Sources/Specto/Views/PlayerBarMarqueeText.swift`); this one ends
/// in an ellipsis. Same name and parameters, so the Mac's bar builds it unchanged.
struct PlayerBarMarqueeText: View {
    let text: String
    let font: UIFont
    let color: UIColor
    let height: CGFloat
    let reduceMotion: Bool

    var body: some View {
        Text(verbatim: self.text)
            .font(Font(self.font))
            .foregroundStyle(Color(uiColor: self.color))
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(height: self.height)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isStaticText)
    }
}

extension UIColor {
    /// AppKit's name for the text color the Mac's bar gives its title.
    static var labelColor: UIColor {
        .label
    }
}
