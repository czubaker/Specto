import Foundation
import os
import Security

// MARK: - LegacyKeychainItem

/// A generic-password item that Specto 1.0.0 and 1.0.1 kept in the login Keychain.
///
/// Release builds are ad-hoc signed, so the Keychain knows each build only by its
/// code hash, and every update had to ask for the user's password before it could
/// read the items the previous build wrote (ADR-0058). Specto now reads each item
/// at most once, to move it into a file.
enum LegacyKeychainItem {
    enum ReadResult: Equatable, Sendable {
        case data(Data)
        case notFound
        /// The user denied access, or the Keychain failed.
        case failure(OSStatus)
    }

    static func read(service: String, account: String) -> ReadResult {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data else { return .failure(errSecDecode) }
            return .data(data)
        case errSecItemNotFound:
            return .notFound
        default:
            return .failure(status)
        }
    }

    /// Returns true when the item is gone.
    static func delete(service: String, account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

// MARK: - LegacyKeychainMigration

/// Moves legacy Keychain items into their new storage, once.
enum LegacyKeychainMigration {
    struct Item {
        let service: String
        let account: String
        /// Stores the item's data in its new place. Returning false keeps the item
        /// in the Keychain and stops the items after it.
        let importData: (Data) -> Bool
    }

    /// Moves `items` in order, unless `completionKey` says the migration already ran.
    ///
    /// The key is set before the first read: a read can wait on a password prompt,
    /// and a migration that the user denies, or quits during, must not ask again
    /// at every launch. An item that can't be read or stored stops the items after
    /// it, so a later item never arrives without an earlier one that qualifies it.
    static func runOnce(
        completionKey: String,
        items: [Item],
        logger: Logger,
        defaults: UserDefaults = .standard,
        read: (_ service: String, _ account: String) -> LegacyKeychainItem.ReadResult
            = LegacyKeychainItem.read(service:account:),
        delete: (_ service: String, _ account: String) -> Bool
            = LegacyKeychainItem.delete(service:account:)
    ) {
        guard !defaults.bool(forKey: completionKey) else { return }
        defaults.set(true, forKey: completionKey)
        _ = defaults.synchronize()

        for item in items {
            switch read(item.service, item.account) {
            case let .data(data):
                guard item.importData(data) else {
                    logger.error("Couldn't store a Keychain item being moved to a file; leaving it in the Keychain")
                    return
                }
                if delete(item.service, item.account) {
                    logger.notice("Moved a Keychain item to a file")
                } else {
                    logger.error("Moved a Keychain item to a file but couldn't delete it from the Keychain")
                }
            case .notFound:
                continue
            case let .failure(status):
                logger.error("Couldn't read a Keychain item to move it to a file: \(status)")
                return
            }
        }
    }
}
