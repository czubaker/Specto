import Foundation
import Observation
import os

// MARK: - SessionCookieStore

/// The Watch's cookie store: the Google session the iPhone handed it, kept in a file.
///
/// The iPhone, iPad and Mac apps read cookies from WebKit (`WebKitManager`). The Watch has no
/// WebKit, so the shared API clients find this class under that name here: all they ask of it is
/// `authMaterial(for:)`, which `WebKitManager+AuthMaterial.swift` builds on `getAllCookies()`.
@MainActor
@Observable
final class SessionCookieStore {
    static let shared = SessionCookieStore()

    /// The session in use; nil until the iPhone sends one, and again after it signs out.
    private(set) var session: LinkedSession?

    @ObservationIgnored private var cookies: [HTTPCookie] = []
    @ObservationIgnored private let fileURL: URL?
    @ObservationIgnored private let logger = DiagnosticsLogger.auth

    init(fileURL: URL? = SessionCookieStore.defaultFileURL) {
        self.fileURL = fileURL
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let stored = try? JSONDecoder().decode(LinkedSession.self, from: data)
        {
            self.adopt(stored)
        }
    }

    func getAllCookies() async -> [HTTPCookie] {
        self.cookies
    }

    /// Replaces the session with the one the iPhone sent; nil signs the Watch out.
    /// Returns whether anything changed.
    @discardableResult
    func replace(with session: LinkedSession?) -> Bool {
        guard session != self.session else { return false }
        self.adopt(session)
        self.persist(session)
        return true
    }

    private func adopt(_ session: LinkedSession?) {
        self.session = session
        self.cookies = session?.cookies.compactMap(\.httpCookie) ?? []
    }

    private func persist(_ session: LinkedSession?) {
        guard let fileURL else { return }
        do {
            guard let session else {
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    try FileManager.default.removeItem(at: fileURL)
                }
                return
            }
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            // Encrypted at rest and unreadable until the Watch has been unlocked once after a
            // restart, like the Mac's `cookies.dat` is owner-only (ADR-0058).
            try JSONEncoder().encode(session).write(
                to: fileURL,
                options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
            )
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var url = fileURL
            try url.setResourceValues(values)
        } catch {
            self.logger.error("Could not save the linked session: \(error.localizedDescription)")
        }
    }

    nonisolated static var defaultFileURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Specto", isDirectory: true)
            .appendingPathComponent("linked-session.json")
    }
}

/// The name the shared API clients know the cookie store by.
typealias WebKitManager = SessionCookieStore
