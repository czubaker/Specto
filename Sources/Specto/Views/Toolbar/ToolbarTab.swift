import Foundation

// MARK: - ToolbarTab

/// A tab of a ``ToolbarTabBar``: a section of the main window
/// (``TabBarTab``) or a pane of the Settings window (`SettingsPane`).
protocol ToolbarTab: Hashable {
    /// The tab's name in the toolbar and its menus.
    var displayName: String { get }
    /// Symbol for the tab in the customization sheet and the menus.
    var icon: String { get }
}
