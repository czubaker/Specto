import Foundation

// MARK: - GuestPlaylistLedger

/// The Guest's own playlists that each Google account already has
/// (ADR-0072): created there by Add Guest Library, or copied from it into
/// the Guest. Each is created on an account once, so sending again after
/// Stop, after signing in again, or after a copy from the same account
/// doesn't make duplicates there.
///
/// Accounts are keyed by their durable scope ID, the opaque one their
/// favorites use, which lasts across launches and sign-ins; never by an
/// account ID or email. Transfers wait until the account has one. The values
/// are the Guest's local playlist IDs.
///
/// A playlist is also marked pending right before its create goes out, and
/// the mark is cleared once YouTube refuses it or turned into a record once
/// it may exist. A mark left by quitting mid-create counts as on the
/// account, since YouTube may have made it.
struct GuestPlaylistLedger {
    static let defaultsKey = "guestLibrary.playlistsOnAccounts"
    static let pendingDefaultsKey = "guestLibrary.playlistsPendingOnAccounts"

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The playlists the account has, or may have: recorded or pending.
    func playlistIDs(onAccount scopeID: String) -> Set<String> {
        Set(self.stored(Self.defaultsKey)[scopeID] ?? []).union(self.stored(Self.pendingDefaultsKey)[scopeID] ?? [])
    }

    func record(_ playlistIDs: some Sequence<String>, onAccount scopeID: String) {
        let ids = Array(playlistIDs)
        self.update(Self.defaultsKey, onAccount: scopeID) { $0.formUnion(ids) }
        self.update(Self.pendingDefaultsKey, onAccount: scopeID) { $0.subtract(ids) }
    }

    /// Marks a playlist whose create is about to go out.
    func markPending(_ playlistID: String, onAccount scopeID: String) {
        self.update(Self.pendingDefaultsKey, onAccount: scopeID) { _ = $0.insert(playlistID) }
    }

    /// Clears the mark of a create YouTube refused, so it can be sent again.
    func clearPending(_ playlistID: String, onAccount scopeID: String) {
        self.update(Self.pendingDefaultsKey, onAccount: scopeID) { _ = $0.remove(playlistID) }
    }

    private func update(_ key: String, onAccount scopeID: String, _ change: (inout Set<String>) -> Void) {
        var stored = self.stored(key)
        var ids = Set(stored[scopeID] ?? [])
        let before = ids
        change(&ids)
        guard ids != before else { return }
        stored[scopeID] = ids.isEmpty ? nil : ids.sorted()
        self.defaults.set(stored, forKey: key)
    }

    private func stored(_ key: String) -> [String: [String]] {
        self.defaults.dictionary(forKey: key) as? [String: [String]] ?? [:]
    }
}
