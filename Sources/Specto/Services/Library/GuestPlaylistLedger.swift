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
struct GuestPlaylistLedger {
    static let defaultsKey = "guestLibrary.playlistsOnAccounts"

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func playlistIDs(onAccount scopeID: String) -> Set<String> {
        Set(self.stored()[scopeID] ?? [])
    }

    func record(_ playlistIDs: some Sequence<String>, onAccount scopeID: String) {
        var stored = self.stored()
        var ids = Set(stored[scopeID] ?? [])
        let before = ids.count
        ids.formUnion(playlistIDs)
        guard ids.count != before else { return }
        stored[scopeID] = ids.sorted()
        self.defaults.set(stored, forKey: Self.defaultsKey)
    }

    private func stored() -> [String: [String]] {
        self.defaults.dictionary(forKey: Self.defaultsKey) as? [String: [String]] ?? [:]
    }
}
