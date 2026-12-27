import SwiftUI

// MARK: - RequiresIntelligenceModifier

/// Shows its content only while Apple Intelligence is available.
/// Use `.requiresIntelligence()` on AI-powered buttons and controls.
@available(macOS 26.0, *)
struct RequiresIntelligenceModifier: ViewModifier {
    func body(content: Content) -> some View {
        // The service is `@Observable`, so a change in availability updates the view.
        if FoundationModelsService.shared.isAvailable {
            content
        }
    }
}

// MARK: - View Extension

@available(macOS 26.0, *)
extension View {
    /// Hides this view while Apple Intelligence is unavailable.
    func requiresIntelligence() -> some View {
        self.modifier(RequiresIntelligenceModifier())
    }
}
