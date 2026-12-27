import Foundation
import Testing
@testable import Specto

// MARK: - FoundationModelsServiceTests

/// Tests for FoundationModelsService availability and session creation.
@Suite(.tags(.api), .serialized)
@MainActor
struct FoundationModelsServiceTests {
    // MARK: - Availability Tests

    @Test("isAvailable returns false when disabled by user")
    func isAvailableFalseWhenDisabled() {
        guard #available(macOS 26.0, *) else { return }

        let service = FoundationModelsService.shared

        // Save original state
        let originalDisabled = service.isDisabledByUser

        // Disable
        service.isDisabledByUser = true
        #expect(service.isAvailable == false)

        // Restore
        service.isDisabledByUser = originalDisabled
    }

    @Test("isDisabledByUser persists to UserDefaults")
    func isDisabledByUserPersists() {
        guard #available(macOS 26.0, *) else { return }

        let service = FoundationModelsService.shared
        let key = "intelligence.disabled"

        // Save original state
        let originalDisabled = service.isDisabledByUser
        let originalDefault = UserDefaults.standard.bool(forKey: key)

        // Set to true
        service.isDisabledByUser = true
        #expect(UserDefaults.standard.bool(forKey: key) == true)

        // Set to false
        service.isDisabledByUser = false
        #expect(UserDefaults.standard.bool(forKey: key) == false)

        // Restore
        service.isDisabledByUser = originalDisabled
        UserDefaults.standard.set(originalDefault, forKey: key)
    }

    // MARK: - Session Creation Tests

    @Test("createCommandSession returns nil when unavailable")
    func createCommandSessionNilWhenUnavailable() {
        guard #available(macOS 26.0, *) else { return }

        let service = FoundationModelsService.shared

        // Save original state
        let originalDisabled = service.isDisabledByUser

        // Disable AI
        service.isDisabledByUser = true

        let session = service.createCommandSession(instructions: "Test instructions")

        #expect(session == nil)

        // Restore
        service.isDisabledByUser = originalDisabled
    }

    @Test("createAnalysisSession returns nil when unavailable")
    func createAnalysisSessionNilWhenUnavailable() {
        guard #available(macOS 26.0, *) else { return }

        let service = FoundationModelsService.shared

        // Save original state
        let originalDisabled = service.isDisabledByUser

        // Disable AI
        service.isDisabledByUser = true

        let session = service.createAnalysisSession(instructions: "Test instructions")

        #expect(session == nil)

        // Restore
        service.isDisabledByUser = originalDisabled
    }
}
