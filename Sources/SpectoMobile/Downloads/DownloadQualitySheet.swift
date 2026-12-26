import SwiftUI

// MARK: - DownloadOptionsLoader

/// Asks YouTube what a video can be downloaded in, and how large each file is.
private enum DownloadOptionsLoader {
    /// The request is the one Specto's own player asks for a stream with
    /// (`YouTubeStreamResolver`): signed out, so a video that needs the account has no list.
    static func options(for videoId: String) async -> [DownloadOption] {
        let language = await SettingsManager.shared.contentLanguage.apiLanguageCode
        let session = YouTubeStreamResolver.makeSession()
        defer { session.finishTasksAndInvalidate() }
        guard let request = try? YouTubeStreamResolver.playerRequest(videoId: videoId, language: language),
              let (data, _) = try? await session.data(for: request),
              let player = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [] }
        return DownloadOption.options(inPlayer: player)
    }
}

// MARK: - DownloadQualitySheet

/// What Download asks first: the qualities the video has, each with about the size of its file.
/// A tap on one starts the download.
struct DownloadQualitySheet: View {
    @Environment(\.dismiss) private var dismiss

    let video: YouTubeVideo

    /// Nil while YouTube is being asked.
    @State private var options: [DownloadOption]?

    private var hasSizes: Bool {
        self.options?.contains { $0.byteCount != nil } ?? true
    }

    var body: some View {
        NavigationStack {
            List {
                if let options {
                    Section {
                        ForEach(options) { option in
                            self.row(option)
                        }
                    } footer: {
                        VStack(alignment: .leading, spacing: 6) {
                            if !self.hasSizes {
                                Text(String(localized: "YouTube didn't say how large this video is."))
                            }
                            Text(String(
                                localized: "A downloaded video plays without a connection. Specto has to stay open while a video downloads."
                            ))
                        }
                    }
                }
            }
            .overlay {
                if self.options == nil {
                    ProgressView()
                        .controlSize(.large)
                }
            }
            .navigationTitle(String(localized: "Download Quality"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) {
                        self.dismiss()
                    }
                }
            }
            .task {
                let known = await DownloadOptionsLoader.options(for: self.video.videoId)
                guard !Task.isCancelled else { return }
                self.options = known.isEmpty ? DownloadOption.withoutSizes : known
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ option: DownloadOption) -> some View {
        Button {
            VideoDownloads.shared.download(self.video, height: option.height)
            self.dismiss()
        } label: {
            HStack {
                Text(verbatim: "\(option.height)p")
                Spacer(minLength: 12)
                if let byteCount = option.byteCount {
                    Text(verbatim: "≈ \(ByteCountFormatter.string(fromByteCount: byteCount, countStyle: .file))")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
