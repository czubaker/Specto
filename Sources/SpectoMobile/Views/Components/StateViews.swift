import SwiftUI

// MARK: - PageStateView

/// What a page shows instead of its content: a spinner while it first loads, the error with a
/// retry button, or `empty` once it loaded with nothing in it.
struct PageStateView<Empty: View>: View {
    let state: LoadingState
    let isEmpty: Bool
    let retry: () async -> Void
    @ViewBuilder let empty: () -> Empty

    var body: some View {
        switch self.state {
        case .idle, .loading:
            ProgressView()
                .controlSize(.large)
                .frame(maxWidth: .infinity, minHeight: 240)
        case let .error(error) where PlayerBarPlace.shared.hasPlayerBar:
            // The Mac's own, in a window with the Mac's player bar.
            ErrorView(error: error) {
                Task { await self.retry() }
            }
        case let .error(error):
            ContentUnavailableView {
                Label(error.title, systemImage: "exclamationmark.triangle")
            } description: {
                Text(error.message)
            } actions: {
                if error.isRetryable {
                    Button(String(localized: "Try Again")) {
                        Task { await self.retry() }
                    }
                    .buttonStyle(.glassProminent)
                }
            }
        case .loaded, .loadingMore:
            if self.isEmpty {
                self.empty()
            }
        }
    }
}

// MARK: - LoadingMoreFooter

/// The spinner under a list while its next page loads.
struct LoadingMoreFooter: View {
    let isLoading: Bool

    var body: some View {
        if self.isLoading {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
        }
    }
}

// MARK: - SignInPrompt

/// What account pages show while nobody is signed in.
struct SignInPrompt: View {
    @Environment(AuthService.self) private var authService

    let message: String

    var body: some View {
        ContentUnavailableView {
            Label(String(localized: "Not signed in"), systemImage: "person.crop.circle.badge.questionmark")
        } description: {
            Text(self.message)
        } actions: {
            Button(String(localized: "Sign in with Google")) {
                self.authService.startLogin()
            }
            .buttonStyle(.glassProminent)
        }
    }
}
