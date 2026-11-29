import SwiftUI

// MARK: - YouTubeWatchDescription

/// The video's description under its title, three lines until expanded, with
/// its links and timestamps clickable. While collapsed, a click anywhere on
/// it expands it, as on youtube.com; Show More does too, and Show Less
/// folds it again.
struct YouTubeWatchDescription: View {
    let text: String
    /// Timestamps up to this many seconds seek the video; 0 links none.
    let linkDuration: TimeInterval

    @Environment(YouTubePlayerService.self) private var youtubePlayer
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(YouTubeLinkedText.attributed(self.text, duration: self.linkDuration))
                .font(.system(size: 13))
                .foregroundStyle(.primary)
                .lineLimit(self.isExpanded ? nil : 3)
                .textSelection(.enabled)
                .youtubeSeekLinks(self.youtubePlayer)
                .frame(maxWidth: .infinity, alignment: .leading)

            // Sets the state it shows rather than toggling: while collapsed,
            // the block's own click expands it in the same click.
            let expands = !self.isExpanded
            Button {
                withAnimation(AppAnimation.quick) {
                    self.isExpanded = expands
                }
            } label: {
                Text(self.isExpanded ? String(localized: "Show Less") : String(localized: "Show More"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .youtubeWatchPanel()
        .contentShape(.rect)
        // Alongside the text's own selection and links, which a plain tap
        // gesture would lose to; only while collapsed, so Show Less folds it.
        .simultaneousGesture(
            TapGesture().onEnded {
                withAnimation(AppAnimation.quick) {
                    self.isExpanded = true
                }
            },
            including: self.isExpanded ? .subviews : .all
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Description"))
    }
}

// MARK: - Watch Page Panels

extension View {
    /// The well under the watch page's in-page panels (description, summary,
    /// live chat, lyrics), so they read as one family. They scroll with the
    /// page, so they are content, not glass; the queue and Ask Gemini panels
    /// that float over the page are the glass ones.
    func youtubeWatchPanel() -> some View {
        self
            .background(.quaternary.opacity(0.5), in: .rounded(CornerRadius.large))
            .clipShape(.rounded(CornerRadius.large))
    }
}
