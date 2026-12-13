import Observation
import SwiftUI

// MARK: - AdBlockingOffer

/// Offers the ad blocker where it is missed: once when the app is first opened, and on the video
/// while YouTube plays an ad.
///
/// On the Mac the add-on is something a user goes looking for in Settings. On a phone the first
/// thing a new user gets is an ad, with nothing saying there is a way out of it. Nothing is
/// downloaded before the user says so; the offer only puts the Install button where it is wanted
/// (ADR-0045).
@MainActor
@Observable
final class AdBlockingOffer {
    static let shared = AdBlockingOffer()

    /// The offer's sheet is up.
    var isPresented = false

    private static let wasOfferedKey = "adBlocking.wasOffered"

    /// Whether the ad blocker is installed and turned on.
    var isBlocking: Bool {
        AddonInstaller.shared.installedExtension(for: .adBlocker)?.isEnabled == true
    }

    /// Shows the offer the first time the app runs without the add-on.
    func presentOnFirstLaunch() {
        #if DEBUG
            // A test run that opens a video by itself has nobody to answer the offer.
            guard UserDefaults.standard.string(forKey: "SpectoOpenVideo") == nil else { return }
        #endif
        guard !UserDefaults.standard.bool(forKey: Self.wasOfferedKey),
              !UITestConfig.isUITestMode,
              AddonInstaller.shared.installedExtension(for: .adBlocker) == nil
        else { return }
        UserDefaults.standard.set(true, forKey: Self.wasOfferedKey)
        self.isPresented = true
    }
}

// MARK: - AdBlockerSetup

/// Installing the ad blocker and turning it on: the download, the review of its access, and
/// the approval, with what each screen needs to show of it.
///
/// The screens present the review from a view that stays put (the Settings form, the offer's
/// own sheet). Presented from a row of the Settings list it closed itself the first time: the
/// list gains rows the moment the add-on is installed, and the row that held the sheet was
/// built anew.
@MainActor
@Observable
final class AdBlockerSetup {
    /// The access waiting for the user's yes.
    var review: ExtensionPermissionReview?
    var failure: String?
    private(set) var isWorking = false

    let addon = Addon.adBlocker

    private var installer: AddonInstaller {
        AddonInstaller.shared
    }

    private var manager: ExtensionsManager {
        ExtensionsManager.shared
    }

    var installed: ManagedExtension? {
        self.installer.installedExtension(for: self.addon)
    }

    var isBusy: Bool {
        self.isWorking || self.installer.phases[self.addon] != nil
    }

    /// Downloads the add-on, unless it is there already, and asks for the review of its access.
    func install() async {
        self.isWorking = true
        defer { self.isWorking = false }
        do {
            let id = if let installed = self.installed {
                installed.id
            } else {
                try await self.installer.install(self.addon)
            }
            self.review = try await self.manager.permissionReview(id: id)
        } catch is CancellationError {
            return
        } catch {
            DiagnosticsLogger.extensions.error("Failed to install addon: \(error.localizedDescription, privacy: .public)")
            self.failure = error.localizedDescription
        }
    }

    /// Asks for the review of an update that wants other access than was approved.
    func reviewUpdate() async {
        guard let installed = self.installed else { return }
        self.isWorking = true
        defer { self.isWorking = false }
        do {
            self.review = try await self.manager.stagedUpdateReview(id: installed.id)
        } catch {
            self.failure = error.localizedDescription
        }
    }

    func remove() async {
        self.isWorking = true
        defer { self.isWorking = false }
        await self.installer.remove(self.addon)
    }

    /// The user's yes. Returns whether the add-on is now on.
    @discardableResult
    func approve(_ review: ExtensionPermissionReview, player: YouTubePlayerService) async -> Bool {
        do {
            if review.isUpdate {
                // The update itself waits for the next launch, like any other.
                try await self.manager.approveStagedUpdate(review)
                self.review = nil
                return true
            }
            try await self.manager.approveExtension(review)
            self.review = nil
            // Loaded now, for the videos opened from here on.
            await WebKitManager.shared.loadExtensions()
            // The page that is playing was loaded without the blocker; loaded again, it has it.
            if MobilePlaybackController.shared.engine == .web, player.currentVideo != nil {
                player.reloadCurrentVideo()
                player.resume()
            }
            return true
        } catch {
            self.review = nil
            self.failure = error.localizedDescription
            return false
        }
    }
}

extension View {
    /// The review sheet and the error alert of an ad blocker setup, on a view that stays put.
    func adBlockerSetup(_ setup: AdBlockerSetup, player: YouTubePlayerService, onTurnedOn: @escaping () -> Void = {}) -> some View {
        @Bindable var setup = setup
        return self
            .sheet(item: $setup.review) { review in
                AddonReviewSheet(review: review) {
                    if await setup.approve(review, player: player), !review.isUpdate {
                        onTurnedOn()
                    }
                }
            }
            .alert(String(localized: "Extension Error"), isPresented: Binding(
                get: { setup.failure != nil },
                set: {
                    if !$0 {
                        setup.failure = nil
                    }
                }
            )) {
                Button(String(localized: "OK"), role: .cancel) {}
            } message: {
                Text(setup.failure ?? "")
            }
    }
}

// MARK: - AdBlockingOfferSheet

/// What the ad blocker is and where it comes from, with Install: the download, the review of
/// its access and turning it on, one after the other.
struct AdBlockingOfferSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(YouTubePlayerService.self) private var player

    @State private var setup = AdBlockerSetup()
    /// How tall what the sheet says is, at the width it has.
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        // As tall as what it says, whatever the device, the language and the text size. Half a
        // screen, which fits an iPhone in English, is half a small card on an iPad, where the
        // note under the add-on's name was cut off after its first line. Text too large for
        // any sheet scrolls.
        ScrollView {
            self.content
                .padding(24)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { height in
                    self.contentHeight = height
                }
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([self.contentHeight > 0 ? .height(self.contentHeight) : .medium])
        .interactiveDismissDisabled(self.setup.isBusy)
        .adBlockerSetup(self.setup, player: self.player) {
            self.dismiss()
        }
    }

    private var content: some View {
        VStack(spacing: 14) {
            Image(systemName: self.setup.addon.systemImage)
                .font(.system(size: 48))
                .foregroundStyle(.tint)
                .padding(.top, 8)
                .accessibilityHidden(true)
            Text(String(localized: "Ad Blocking"))
                .font(.title2.weight(.bold))
            VStack(spacing: 6) {
                Text(self.setup.addon.name)
                    .font(.headline)
                Text(self.setup.addon.summary)
                    .foregroundStyle(.secondary)
                Text(String(localized: "Downloaded from each project's official releases. Removing an addon deletes its files and data."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.top, 6)
            }
            .multilineTextAlignment(.center)
            .padding(.bottom, 8)
            Button {
                Task { await self.setup.install() }
            } label: {
                ZStack {
                    if self.setup.isBusy {
                        ProgressView()
                    } else {
                        Text(String(localized: "Install"))
                            .fontWeight(.semibold)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 30)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .disabled(self.setup.isBusy)
            Button(String(localized: "Not Now")) {
                self.dismiss()
            }
            .disabled(self.setup.isBusy)
            .padding(.bottom, 4)
        }
    }
}
