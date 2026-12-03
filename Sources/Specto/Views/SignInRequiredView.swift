import SwiftUI

/// Lightweight empty state for routes that need a YouTube account.
/// Guest mode still supports public browsing/search/playback, while personal
/// collections and mutations route here until the user signs in.
struct SignInRequiredView: View {
    let title: String
    let message: String

    @Environment(AuthService.self) private var authService
    @Environment(AccountService.self) private var accountService

    var body: some View {
        let shouldExitGuestMode = self.authService.state.isLoggedIn && self.authService.isGuestModeEnabled

        // The system's empty-state layout, as the other empty and error
        // states (`ErrorView`) use.
        ContentUnavailableView {
            Label(self.title, systemImage: "person.crop.circle.badge.exclamationmark")
        } description: {
            Text(self.message)
                .frame(maxWidth: 360)
        } actions: {
            Button {
                if shouldExitGuestMode {
                    Task { @MainActor in
                        await self.authService.exitGuestMode(activeAccountID: self.accountService.currentAccount?.id)
                    }
                } else {
                    self.authService.startLogin()
                }
            } label: {
                Text(shouldExitGuestMode ? String(localized: "Use Google Account") : String(localized: "Sign In"))
                    .font(.headline)
                    .frame(minWidth: 140)
            }
            .compatGlassProminentButton()
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#Preview {
    let authService = AuthService()
    let ytMusicClient = YTMusicClient(authService: authService)
    let accountService = AccountService(ytMusicClient: ytMusicClient, authService: authService)

    SignInRequiredView(
        title: "Sign in required",
        message: "Sign in to access your library."
    )
    .environment(authService)
    .environment(accountService)
}
