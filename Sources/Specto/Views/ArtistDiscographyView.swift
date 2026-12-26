import SwiftUI

/// View displaying an artist's full discography behind an Albums-shelf "See all".
struct ArtistDiscographyView: View {
    @State var viewModel: ArtistDiscographyViewModel

    var body: some View {
        Group {
            switch self.viewModel.loadingState {
            case .idle, .loading:
                if self.viewModel.albums.isEmpty {
                    LoadingView(String(localized: "Loading discography..."))
                } else {
                    self.gridView
                }
            case .loaded, .loadingMore:
                self.gridView
            case let .error(error):
                ErrorView(error: error) {
                    Task { await self.viewModel.load() }
                }
            }
        }
        .navigationTitle(self.viewModel.destination.sectionTitle)
        .toolbarBackgroundVisibility(.hidden, for: .automatic)
        .topFade()
        .playerBarPage()
        .task {
            if self.viewModel.loadingState == .idle {
                await self.viewModel.load()
            }
        }
    }

    private var gridView: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 160), spacing: 16, alignment: .top)],
                spacing: 20
            ) {
                ForEach(self.viewModel.albums) { album in
                    NavigationLink(value: album.detailPlaylist()) {
                        self.albumCard(album)
                    }
                    .buttonStyle(.interactiveCard(showShadow: false, hoverScale: 1))
                    .cardHoverTracking()
                    .contextMenu {
                        AlbumContextMenu(album: album, client: self.viewModel.client)
                    }
                }
            }
            .padding(24)
        }
    }

    private func albumCard(_ album: Album) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            CachedAsyncImage(url: album.thumbnailURL?.highQualityThumbnailURL, targetSize: CGSize(width: 160, height: 160)) { image in
                image
                    .resizable()
                    .scaledToFill()
            } placeholder: {
                Rectangle()
                    .fill(.quaternary)
                    .overlay {
                        Image(systemName: "square.stack")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                    }
            }
            .frame(width: 160, height: 160)
            .clipShape(.rounded(CornerRadius.medium))
            .cardArtworkHoverLift(in: .rounded(CornerRadius.medium))

            Text(album.title)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(width: 160, alignment: .leading)

            if let year = album.year {
                Text(year)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 160, alignment: .leading)
            }
        }
    }
}
