import Foundation
import Observation

// MARK: - MacHomeSettings

/// What the Mac keeps about YouTube's Home: the order of its parts, the parts left out, and
/// whether the categories are buttons or rows (`HomePart`, ADR-0081). The iPhone and iPad app
/// keeps the same three under its own keys (`SettingsManager+Mobile.swift`).
@MainActor
@Observable
final class MacHomeSettings {
    static let shared = MacHomeSettings()

    private enum Keys {
        static let parts = "settings.youtube.home.parts"
        static let hiddenParts = "settings.youtube.home.hiddenParts"
        static let categoriesAsButtons = "settings.youtube.home.categoriesAsButtons"
    }

    @ObservationIgnored private let defaults: UserDefaults

    var partNames: [String] {
        didSet { self.defaults.set(self.partNames, forKey: Keys.parts) }
    }

    var hiddenPartNames: [String] {
        didSet { self.defaults.set(self.hiddenPartNames, forKey: Keys.hiddenParts) }
    }

    var categoriesAsButtons: Bool {
        didSet { self.defaults.set(self.categoriesAsButtons, forKey: Keys.categoriesAsButtons) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.partNames = defaults.stringArray(forKey: Keys.parts) ?? HomePart.standardOrder.map(\.rawValue)
        self.hiddenPartNames = defaults.stringArray(forKey: Keys.hiddenParts) ?? []
        self.categoriesAsButtons = defaults.object(forKey: Keys.categoriesAsButtons) as? Bool ?? true
    }
}

extension SettingsManager {
    /// Home's parts by name, top to bottom (`homeParts`).
    var homePartNames: [String] {
        get { MacHomeSettings.shared.partNames }
        set { MacHomeSettings.shared.partNames = newValue }
    }

    /// The parts of Home that are left out; each keeps its place in the order.
    var hiddenHomePartNames: [String] {
        get { MacHomeSettings.shared.hiddenPartNames }
        set { MacHomeSettings.shared.hiddenPartNames = newValue }
    }

    /// Whether YouTube's categories are a row of buttons above the recommendations, or a row
    /// of videos each, as Home was before 1.10.0.
    var homeCategoriesAsButtons: Bool {
        get { MacHomeSettings.shared.categoriesAsButtons }
        set { MacHomeSettings.shared.categoriesAsButtons = newValue }
    }
}
