import SwiftUI
import WatchKit

// MARK: - WatchDestination

/// A list the Watch app can open from its first screen.
enum WatchDestination: Hashable {
    case subscriptions
    case home
    case watchLater
    case history
    case search
    case nowPlaying
    case video(YouTubeVideo)
}

// MARK: - WatchRootView

/// The Watch app's first screen: the lists it offers, or how to sign in when it has no session.
struct WatchRootView: View {
    @Environment(WatchServices.self) private var services
    @Environment(AuthService.self) private var authService
    @Environment(PhoneLink.self) private var phone

    @State private var router = WatchRouter()

    var body: some View {
        @Bindable var router = self.router

        NavigationStack(path: $router.path) {
            self.menu
                .navigationTitle(Text(verbatim: "Specto"))
                .navigationDestination(for: WatchDestination.self) { destination in
                    switch destination {
                    case .subscriptions:
                        WatchSubscriptionsList()
                    case .home:
                        WatchHomeList()
                    case .watchLater:
                        WatchPlaylistList(playlistId: "WL", title: String(localized: "Watch Later"))
                    case .history:
                        WatchHistoryList()
                    case .search:
                        WatchSearchView()
                    case .nowPlaying:
                        NowPlayingView()
                    case let .video(video):
                        WatchVideoDetail(video: video)
                    }
                }
        }
        // Lists rebuild their view models when the session changes.
        .id(self.services.contentGeneration)
        .environment(self.router)
    }

    /// Search and playback work for anyone; the account's own lists need the session from the iPhone.
    private var menu: some View {
        List {
            if self.authService.hasPersonalAccount {
                NavigationLink(value: WatchDestination.subscriptions) {
                    Label(String(localized: "Subscriptions"), systemImage: "play.square.stack")
                }
                NavigationLink(value: WatchDestination.home) {
                    Label(String(localized: "Home"), systemImage: "house")
                }
                NavigationLink(value: WatchDestination.watchLater) {
                    Label(String(localized: "Watch Later"), systemImage: "clock")
                }
                NavigationLink(value: WatchDestination.history) {
                    Label(String(localized: "History"), systemImage: "clock.arrow.circlepath")
                }
            }
            NavigationLink(value: WatchDestination.search) {
                Label(String(localized: "Search"), systemImage: "magnifyingglass")
            }
            NavigationLink(value: WatchDestination.nowPlaying) {
                Label(String(localized: "Now Playing"), systemImage: "waveform")
            }
            Section {
                if let name = self.services.store.session?.accountName, self.authService.hasPersonalAccount {
                    Label(name, systemImage: "person.crop.circle")
                        .foregroundStyle(.secondary)
                } else {
                    WatchSignInHint()
                }
            }
        }
    }
}

// MARK: - WatchSignInHint

/// What the Watch shows while it has no session: it signs in through the iPhone.
struct WatchSignInHint: View {
    @Environment(AuthService.self) private var authService
    @Environment(PhoneLink.self) private var phone

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(String(localized: "Sign in on iPhone"), systemImage: "iphone.and.arrow.forward")
                .font(.headline)
            Text(self.authService.needsFreshSession
                ? String(localized: "YouTube asked to sign in again. Open Specto on your iPhone.")
                : String(localized: "Open Specto on your iPhone and sign in. This Watch signs in with it."))
                .font(.footnote)
                .foregroundStyle(.secondary)
            if self.phone.isPhoneReachable {
                Button(String(localized: "Try Again")) {
                    self.phone.requestSession()
                }
            }
        }
        .listRowBackground(Color.clear)
    }
}

// MARK: - WatchRouter

/// The screens open on the Watch, first to last.
@MainActor
@Observable
final class WatchRouter {
    var path: [WatchDestination] = WatchDebugLaunch.initialPath

    /// Opens the system's Now Playing screen, unless it is already the one on top.
    func showNowPlaying() {
        if self.path.last != .nowPlaying {
            self.path.append(.nowPlaying)
        }
    }
}

// MARK: - WatchDebugLaunch

/// Where a debug build starts when told to on launch. A script can't tap the simulator's Watch,
/// so a test run opens the screen it wants to see:
///
///     xcrun simctl launch <watch> com.czubaker.Specto.watchkitapp -SpectoOpenSearch "query"
///     xcrun simctl launch <watch> com.czubaker.Specto.watchkitapp -SpectoOpenVideo <videoId> -SpectoAutoplay YES
enum WatchDebugLaunch {
    static var searchQuery: String? {
        #if DEBUG
            UserDefaults.standard.string(forKey: "SpectoOpenSearch")
        #else
            nil
        #endif
    }

    static var videoId: String? {
        #if DEBUG
            UserDefaults.standard.string(forKey: "SpectoOpenVideo")
        #else
            nil
        #endif
    }

    static var autoplays: Bool {
        #if DEBUG
            UserDefaults.standard.bool(forKey: "SpectoAutoplay")
        #else
            false
        #endif
    }

    /// Asks the iPhone for its session at launch, as Try Again does, even when one is waiting.
    static var asksPhone: Bool {
        #if DEBUG
            UserDefaults.standard.bool(forKey: "SpectoAskPhone")
        #else
            false
        #endif
    }

    static var initialPath: [WatchDestination] {
        if let videoId = self.videoId {
            return [.video(YouTubeVideo(videoId: videoId, title: ""))]
        }
        return self.searchQuery == nil ? [] : [.search]
    }
}
