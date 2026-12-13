import SwiftUI

/// A picture from the network, through the shared `ImageCache`, filling the space it is given.
struct RemoteImage: View {
    let url: URL?

    /// The size it is shown at, in points; the cache keeps a copy scaled down to it.
    var targetSize: CGSize?

    @State private var loaded: (url: URL, image: PlatformImage)?

    var body: some View {
        Rectangle()
            .fill(.quaternary)
            .overlay {
                if let image = self.currentImage {
                    Image(platformImage: image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                }
            }
            .clipped()
            .task(id: self.url) {
                await self.load()
            }
            .accessibilityHidden(true)
    }

    /// How long to wait before asking again for a picture that did not come. The cache keeps no
    /// record of a failure, so without this a card whose one request was lost stays grey for as
    /// long as it stays on screen.
    private static let retryDelays: [Duration] = [.seconds(2), .seconds(6)]

    private func load() async {
        guard let url = self.url else { return }
        if let loaded = self.loaded, loaded.url == url {
            return
        }
        // A picture already in memory is taken into the view's own state, not left to the body's
        // lookup: the body may have been drawn before the picture landed there (a first load cut
        // short by scrolling still finishes in the cache), and the cache may drop it later.
        if let cached = ImageCache.shared.cachedImage(for: url, targetSize: self.targetSize) {
            self.loaded = (url, cached)
            return
        }
        var retryDelays = Self.retryDelays[...]
        while !Task.isCancelled {
            if let image = await ImageCache.shared.image(for: url, targetSize: self.targetSize) {
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.15)) {
                    self.loaded = (url, image)
                }
                return
            }
            guard let delay = retryDelays.popFirst() else { return }
            try? await Task.sleep(for: delay)
        }
    }

    /// The image for the current URL: the loaded one, or one already in memory, so a cell that
    /// scrolls back into view doesn't flash its placeholder.
    private var currentImage: PlatformImage? {
        guard let url = self.url else { return nil }
        if let loaded = self.loaded, loaded.url == url {
            return loaded.image
        }
        return ImageCache.shared.cachedImage(for: url, targetSize: self.targetSize)
    }
}
