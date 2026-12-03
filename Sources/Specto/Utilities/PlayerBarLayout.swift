import CoreGraphics

// MARK: - PlayerBarLayout

/// Shared sizing constants for the audio and video player bars.
enum PlayerBarLayout {
    /// Switches to compact media details below this bar width: where the
    /// details began to crowd the progress bar when the window couldn't get
    /// narrower than 980 points and had a 220-point sidebar.
    static let compactDetailsBreakpoint: CGFloat = 736
}

// MARK: - PlayerBarWidthClass

/// Which side of its breakpoints a player bar's width is on. Wide until
/// measured, as the bar is in the main window.
struct PlayerBarWidthClass: Equatable {
    /// At or below `PlayerBarLayout.compactDetailsBreakpoint`.
    var usesCompactDetails = false
    /// Too narrow for the leading side's details (the YouTube bar in a narrow
    /// pop-out window).
    var hidesDetails = false
}
