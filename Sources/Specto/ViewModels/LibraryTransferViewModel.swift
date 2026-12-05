import Foundation
import Observation

// MARK: - LibraryTransferViewModel

/// Drives Move Library (ADR-0072): the Guest's library to and from a file, in
/// from Google Takeout, and between the Guest and the signed-in Google account.
@MainActor
@Observable
final class LibraryTransferViewModel {
    enum Job: Equatable {
        case importing
        case copying
        case sending
    }

    enum Failure: Equatable {
        case notALibraryFile
        case newerVersion
        /// A Guest library file couldn't be read, so it is protecting itself.
        case libraryReadOnly
        case nothingFound
        /// The account already has everything the Guest would send.
        case nothingToSend
        case signInRequired
        /// A message from the system, such as why a file couldn't be saved.
        case other(String)
    }

    enum Outcome: Equatable {
        case added(GuestLibraryCounts, failures: Int, hasHTMLHistory: Bool)
        case exported
        case sent(GuestLibraryUploader.Result)
        case stopped
        case failed(Failure)
    }

    private(set) var job: Job?
    /// Items handled so far, and of how many when that's known.
    private(set) var progress = 0
    private(set) var progressTotal: Int?
    private(set) var outcome: Outcome?
    /// What the Guest's library holds.
    private(set) var guestCounts: GuestLibraryCounts
    /// Set while the person is asked to confirm sending this to the account.
    var pendingUpload: GuestLibraryUploadPlan?
    var takeoutDestination: TakeoutImporter.PlaylistDestination

    private let guestLibrary: GuestLibrary
    private let authService: AuthService
    private let musicClient: any YTMusicClientProtocol
    private let videoClient: any YouTubeClientProtocol
    private let now: () -> Date
    private let uploadPause: Duration
    /// The signed-in account's opaque content scope, which keys the ledger.
    private let accountScopeID: @MainActor () -> String?
    private let ledger: GuestPlaylistLedger
    /// The account scope the pending plan was worked out for.
    private var pendingUploadScopeID: String?
    private var task: Task<Void, Never>?

    init(
        guestLibrary: GuestLibrary,
        authService: AuthService,
        musicClient: any YTMusicClientProtocol,
        videoClient: any YouTubeClientProtocol,
        takeoutDestination: TakeoutImporter.PlaylistDestination,
        accountScopeID: @escaping @MainActor () -> String? = { nil },
        ledger: GuestPlaylistLedger = GuestPlaylistLedger(),
        uploadPause: Duration = .milliseconds(250),
        now: @escaping () -> Date = Date.init
    ) {
        self.guestLibrary = guestLibrary
        self.authService = authService
        self.musicClient = musicClient
        self.videoClient = videoClient
        self.takeoutDestination = takeoutDestination
        self.uploadPause = uploadPause
        self.accountScopeID = accountScopeID
        self.ledger = ledger
        self.now = now
        guestLibrary.loadIfNeeded()
        self.guestCounts = GuestLibraryCounts(library: guestLibrary.snapshot, history: guestLibrary.historySnapshot)
    }

    var isWorking: Bool {
        self.job != nil
    }

    /// Copying from and sending to Google need a signed-in account.
    var hasGoogleAccount: Bool {
        self.authService.hasPersonalAccount
    }

    /// The Guest has something to send: history stays on this Mac.
    var canSendToGoogle: Bool {
        var counts = self.guestCounts
        counts.history = 0
        return self.hasGoogleAccount && !counts.isEmpty && !self.isWorking
    }

    // MARK: Library file

    func exportLibrary(to url: URL) {
        guard !self.isWorking else { return }
        self.guestLibrary.loadIfNeeded()
        let archive = GuestLibraryArchive(
            library: self.guestLibrary.snapshot,
            history: self.guestLibrary.historySnapshot,
            exportedAt: self.now()
        )
        do {
            try archive.encoded().write(to: url, options: .atomic)
            self.outcome = .exported
        } catch {
            self.outcome = .failed(.other(error.localizedDescription))
        }
    }

    func importLibrary(from url: URL) {
        guard !self.isWorking else { return }
        let archive: GuestLibraryArchive
        do {
            archive = try GuestLibraryArchive.decode(Data(contentsOf: url))
        } catch GuestLibraryArchive.ReadError.newerVersion {
            self.outcome = .failed(.newerVersion)
            return
        } catch GuestLibraryArchive.ReadError.notALibraryFile {
            self.outcome = .failed(.notALibraryFile)
            return
        } catch {
            self.outcome = .failed(.other(error.localizedDescription))
            return
        }
        self.merge(library: archive.library, history: archive.history, failures: 0, hasHTMLHistory: false)
    }

    // MARK: Google Takeout

    func importTakeout(from urls: [URL]) {
        guard !self.isWorking else { return }
        let destination = self.takeoutDestination
        let librarySongsTitle = String(localized: "Library Songs")
        let now = self.now()
        self.begin(.importing, total: nil)
        self.task = Task {
            // Off the main actor; Stop reaches the read, which checks for it.
            let reader = Task.detached(priority: .userInitiated) {
                TakeoutImporter.read(urls: urls, destination: destination, librarySongsTitle: librarySongsTitle, now: now)
            }
            let result = await withTaskCancellationHandler {
                await reader.value
            } onCancel: {
                reader.cancel()
            }
            defer { self.end() }
            guard !Task.isCancelled else {
                self.outcome = .stopped
                return
            }
            guard !result.counts.isEmpty || result.hasHTMLHistory else {
                self.outcome = .failed(.nothingFound)
                return
            }
            self.merge(library: result.library, history: result.history, failures: 0, hasHTMLHistory: result.hasHTMLHistory)
        }
    }

    // MARK: Google account

    /// Reads the signed-in account's library and adds it to the Guest's.
    func copyFromGoogle() {
        guard !self.isWorking, self.hasGoogleAccount else { return }
        let isCurrent = self.accountCheck()
        let scopeID = self.accountScopeID()
        let copier = GoogleLibraryCopier(
            musicClient: self.musicClient,
            videoClient: self.videoClient,
            isCurrent: isCurrent,
            now: self.now,
            progress: { [weak self] count in self?.progress = count }
        )
        self.begin(.copying, total: nil)
        self.task = Task {
            defer { self.end() }
            do {
                let result = try await copier.copy()
                guard isCurrent() else {
                    self.outcome = .stopped
                    return
                }
                self.merge(library: result.library, history: GuestHistorySnapshot(), failures: result.failures, hasHTMLHistory: false)
                // The copied own playlists are the account's already.
                if let scopeID, case .added = self.outcome {
                    let copied = result.library.playlists.map(\.id) + result.library.videoPlaylists.map(\.id)
                    self.ledger.record(copied, onAccount: scopeID)
                }
            } catch let error as YTMusicError {
                if case .authExpired = error {
                    self.outcome = .failed(.signInRequired)
                } else {
                    self.outcome = .failed(.other(error.localizedDescription))
                }
            } catch {
                self.outcome = .stopped
            }
        }
    }

    /// Works out what the Guest's library would send and asks to confirm it.
    func prepareUpload() {
        guard self.canSendToGoogle else { return }
        self.guestLibrary.loadIfNeeded()
        let scopeID = self.accountScopeID()
        let plan = GuestLibraryUploadPlan(
            library: self.guestLibrary.snapshot,
            skippingPlaylists: scopeID.map { self.ledger.playlistIDs(onAccount: $0) } ?? []
        )
        guard !plan.isEmpty else {
            self.outcome = .failed(.nothingToSend)
            return
        }
        self.pendingUploadScopeID = scopeID
        self.pendingUpload = plan
    }

    /// Sends the confirmed plan. Nothing goes to Google before this.
    func confirmUpload() {
        guard let plan = self.pendingUpload else { return }
        let scopeID = self.pendingUploadScopeID
        self.cancelUpload()
        // The plan skipped what this account has; another account gets a new plan.
        guard !self.isWorking, self.hasGoogleAccount, self.accountScopeID() == scopeID else { return }
        let ledger = self.ledger
        let uploader = GuestLibraryUploader(
            musicClient: self.musicClient,
            videoClient: self.videoClient,
            isCurrent: self.accountCheck(),
            pause: self.uploadPause,
            progress: { [weak self] count in self?.progress = count },
            playlistCreated: { playlistID in
                if let scopeID {
                    ledger.record([playlistID], onAccount: scopeID)
                }
            }
        )
        self.begin(.sending, total: plan.items.count)
        self.task = Task {
            let result = await uploader.send(plan)
            self.outcome = .sent(result)
            self.end()
        }
    }

    func cancelUpload() {
        self.pendingUpload = nil
        self.pendingUploadScopeID = nil
    }

    /// Stops the import, copy, or transfer under way.
    func stop() {
        self.task?.cancel()
    }

    /// Waits for the job under way, for tests.
    func waitUntilIdle() async {
        await self.task?.value
    }

    // MARK: Helpers

    /// True while the account the job started with is still signed in and
    /// no account boundary has begun.
    private func accountCheck() -> @MainActor () -> Bool {
        let authService = self.authService
        let identity = authService.accountIdentityGeneration
        let boundary = LibraryMutationActions.currentAccountBoundaryGeneration
        return {
            authService.hasPersonalAccount
                && authService.accountIdentityGeneration == identity
                && LibraryMutationActions.isAccountBoundaryCurrent(boundary)
        }
    }

    private func merge(library: GuestLibrarySnapshot, history: GuestHistorySnapshot, failures: Int, hasHTMLHistory: Bool) {
        guard let added = self.guestLibrary.merge(library: library, history: history) else {
            self.outcome = .failed(.libraryReadOnly)
            return
        }
        self.outcome = .added(added, failures: failures, hasHTMLHistory: hasHTMLHistory)
        self.refreshCounts()
    }

    private func begin(_ job: Job, total: Int?) {
        self.job = job
        self.progress = 0
        self.progressTotal = total
        self.outcome = nil
    }

    private func end() {
        self.job = nil
        self.task = nil
        self.refreshCounts()
    }

    private func refreshCounts() {
        self.guestCounts = GuestLibraryCounts(library: self.guestLibrary.snapshot, history: self.guestLibrary.historySnapshot)
    }
}
