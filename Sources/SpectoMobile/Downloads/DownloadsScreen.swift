import SwiftUI

// MARK: - DownloadsScreen

/// The videos kept on the device: the finished ones to watch, the others with how far they are.
struct DownloadsScreen: View {
    @Environment(AppRouter.self) private var router
    @State private var downloads = VideoDownloads.shared

    var body: some View {
        List {
            Section {
                ForEach(self.downloads.videos) { video in
                    Button {
                        self.open(video)
                    } label: {
                        DownloadRow(video: video)
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing) {
                        Button(String(localized: "Remove"), systemImage: "trash", role: .destructive) {
                            self.downloads.remove(video.videoId)
                        }
                        // The app's accent color (`SpectoMobileApp`) would paint this one too.
                        .tint(.red)
                    }
                }
            } footer: {
                if self.downloads.totalByteCount > 0 {
                    Text(ByteCountFormatter.string(fromByteCount: self.downloads.totalByteCount, countStyle: .file))
                }
            }
        }
        .overlay {
            if self.downloads.videos.isEmpty {
                ContentUnavailableView(
                    String(localized: "No Downloads"),
                    systemImage: "arrow.down.circle",
                    description: Text(String(
                        localized: "Download a video from its page to watch it without a connection. Keep Specto open while it downloads."
                    ))
                )
            }
        }
        .navigationTitle(String(localized: "Downloads"))
    }

    private func open(_ video: DownloadedVideo) {
        switch video.status {
        case .finished:
            self.router.open(video: self.downloads.asVideo(video))
            // A download is a video to watch: its own page, in YouTube Music too, where a
            // cover would otherwise lie over the picture.
            PlayerPageChoice.shared.start(on: .video)
        case .failed:
            self.downloads.retry(video.videoId)
        case .waiting:
            self.downloads.resume()
        case .downloading:
            break
        }
    }
}

// MARK: - DownloadRow

/// One video of the list: its picture, title and channel, and under them its size once it is
/// there, or how far the download is.
private struct DownloadRow: View {
    let video: DownloadedVideo

    @State private var downloads = VideoDownloads.shared

    var body: some View {
        HStack(spacing: 12) {
            DownloadThumbnail(videoId: self.video.videoId)
                .frame(width: 124, height: 70)
                .clipShape(.rect(cornerRadius: 10))
                .opacity(self.video.status == .finished ? 1 : 0.55)
            VStack(alignment: .leading, spacing: 3) {
                Text(self.video.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                if let channel = self.video.channelName {
                    Text(channel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                self.state
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var state: some View {
        switch self.video.status {
        case .finished:
            Text(self.facts)
                .font(.caption)
                .foregroundStyle(.secondary)
        case .waiting:
            Text(self.downloads.isWaitingForConnection ? String(localized: "No Connection") : String(localized: "Waiting to download"))
                .font(.caption)
                .foregroundStyle(.secondary)
        case .downloading:
            ProgressView(value: self.downloads.activeVideoId == self.video.videoId ? self.downloads.progress : 0)
                .tint(PackageResourceLookup.brandAccent)
                .padding(.top, 4)
                .accessibilityLabel(String(localized: "Downloading"))
        case .failed:
            Text(self.failureText)
                .font(.caption)
                .foregroundStyle(.red)
            Text(String(localized: "Try Again"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(PackageResourceLookup.brandAccent)
        }
    }

    /// "28:01 · 720p · 214 MB"
    private var facts: String {
        [
            self.video.lengthText,
            self.video.height > 0 ? "\(self.video.height)p" : nil,
            ByteCountFormatter.string(fromByteCount: self.video.byteCount, countStyle: .file),
        ]
        .compactMap(\.self)
        .joined(separator: " · ")
    }

    private var failureText: String {
        switch self.video.failure {
        case .refused:
            self.video.failureReason ?? String(localized: "YouTube won't play this video.")
        case .live:
            String(localized: "Live videos can't be downloaded.")
        case .protected:
            String(localized: "This video is protected and can't be downloaded.")
        case .storage:
            String(localized: "There isn't enough free storage for this video.")
        case .interrupted, nil:
            String(localized: "The download stopped. Check the connection and try again.")
        }
    }
}

// MARK: - DownloadThumbnail

/// A downloaded video's picture, from the file saved with it.
private struct DownloadThumbnail: View {
    let videoId: String

    @State private var downloads = VideoDownloads.shared
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "play.rectangle")
                    .font(.title3)
                    .foregroundStyle(.tertiary)
            }
        }
        .task(id: self.downloads.thumbnailRevision) {
            guard self.image == nil, let url = self.downloads.thumbnailURL(for: self.videoId) else { return }
            self.image = UIImage(contentsOfFile: url.path)
        }
    }
}

// MARK: - DownloadSymbol

/// The symbol that says how far a video's download is.
enum DownloadSymbol {
    static func name(for status: DownloadedVideo.Status?) -> String {
        switch status {
        case nil: "arrow.down.circle"
        case .waiting, .downloading: "arrow.down.circle.dotted"
        case .finished: "arrow.down.circle.fill"
        case .failed: "exclamationmark.circle"
        }
    }
}

// MARK: - DownloadMenuItems

/// What a video's long-press menu offers about its download.
struct DownloadMenuItems: View {
    let video: YouTubeVideo
    /// Asks which quality to download (`DownloadQualitySheet`). The menu is gone by the time the
    /// sheet is up, so the view the menu belongs to shows it.
    let choosesQuality: () -> Void

    @State private var downloads = VideoDownloads.shared

    var body: some View {
        switch self.downloads.status(of: self.video.videoId) {
        case nil:
            Button(String(localized: "Download"), systemImage: "arrow.down.circle") {
                self.choosesQuality()
            }
        case .finished:
            Button(String(localized: "Remove Download"), systemImage: "trash", role: .destructive) {
                self.downloads.remove(self.video.videoId)
            }
        case .failed:
            Button(String(localized: "Try Again"), systemImage: "arrow.clockwise") {
                self.downloads.retry(self.video.videoId)
            }
            Button(String(localized: "Remove Download"), systemImage: "trash", role: .destructive) {
                self.downloads.remove(self.video.videoId)
            }
        case .waiting, .downloading:
            Button(String(localized: "Cancel Download"), systemImage: "xmark.circle", role: .destructive) {
                self.downloads.remove(self.video.videoId)
            }
        }
    }
}
