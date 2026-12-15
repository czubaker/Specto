import CoreGraphics
import Foundation

// MARK: - HomePart

/// One of the parts YouTube's Home is made of, on the Mac, the iPad and the iPhone. Settings puts
/// them in order and can leave any of them out (ADR-0081).
enum HomePart: String, CaseIterable, Identifiable {
    /// The videos begun and not finished.
    case continueWatching
    /// What YouTube sorts its suggestions into: the feed's own shelves and its topics.
    case categories
    /// The feed itself.
    case recommendations

    /// Home as it comes: what was being watched, then the categories, as buttons right above
    /// the recommendations they narrow.
    static let standardOrder: [HomePart] = [.continueWatching, .categories, .recommendations]

    var id: String {
        self.rawValue
    }

    var title: String {
        switch self {
        case .continueWatching: String(localized: "Continue Watching")
        case .categories: String(localized: "Categories")
        case .recommendations: String(localized: "Recommendations")
        }
    }

    var systemImage: String {
        switch self {
        case .continueWatching: "clock.arrow.circlepath"
        case .categories: "square.grid.2x2"
        case .recommendations: "play.rectangle.on.rectangle"
        }
    }
}

// MARK: - HomeLayout

/// Home's parts as a page draws them.
///
/// As buttons, the categories belong to the recommendations: the row sits right above the grid
/// it narrows, wherever Categories is in the order, and never alone under the toolbar. A picked
/// category replaces what is below the row; what is above it, and the row, stay where they are.
struct HomeLayout: Equatable {
    /// One thing Home draws, top to bottom.
    enum Block: Hashable {
        case continueWatching
        /// Every category as a row of videos.
        case categoryRows
        /// The row of buttons, All first.
        case categoryButtons
        case recommendations
        /// The picked category's videos, in the recommendations' place.
        case pickedCategory
    }

    let blocks: [Block]

    /// - Parameters:
    ///   - parts: the parts on screen, top to bottom (`SettingsManager.shownHomeParts`).
    ///   - categoriesAsButtons: the setting, and a feed to go back to: with none (YouTube
    ///     recommends nothing: a guest's Home is rails only), the categories stay rows.
    ///   - hasPickedCategory: a button other than All is picked.
    init(parts: [HomePart], categoriesAsButtons: Bool, hasPickedCategory: Bool) {
        let asButtons = categoriesAsButtons && Self.offersButtons(parts: parts)
        var blocks: [Block] = []
        for part in parts {
            switch part {
            case .continueWatching:
                blocks.append(.continueWatching)
            case .categories:
                if !asButtons {
                    blocks.append(.categoryRows)
                }
            case .recommendations:
                guard asButtons else {
                    blocks.append(.recommendations)
                    continue
                }
                blocks.append(.categoryButtons)
                if hasPickedCategory {
                    blocks.append(.pickedCategory)
                    // What follows the buttons gives way to the category's videos.
                    self.blocks = blocks
                    return
                }
                blocks.append(.recommendations)
            }
        }
        self.blocks = blocks
    }

    /// Buttons choose what stands in the feed's place, so both parts have to be on screen.
    static func offersButtons(parts: [HomePart]) -> Bool {
        parts.contains(.categories) && parts.contains(.recommendations)
    }
}

// MARK: - The gap around the category buttons

extension HomeLayout {
    /// What stands between the category buttons and Home's rows on either side: from the last
    /// line of text in Continue Watching above them to the buttons, and from the buttons to the
    /// first video under them, one gap (asked for on 2026-12-15). Under the buttons it is what each
    /// app had; above them the rail is pulled up to match (`pullUpOfRailAboveButtons`).
    static var categoryButtonsGap: CGFloat {
        #if os(macOS)
            16
        #else
            28
        #endif
    }

    /// Whether the rail right above the buttons, rather than another block or none, is
    /// Continue Watching.
    var hasRailAboveButtons: Bool {
        guard let buttons = self.blocks.firstIndex(of: .categoryButtons), buttons > 0 else { return false }
        return self.blocks[buttons - 1] == .continueWatching
    }

    /// How far Continue Watching is pulled up toward the buttons under it, so that its last line
    /// of text stands `categoryButtonsGap` above them.
    ///
    /// Its cards keep room for every line a card can have, so a row of cards of one height
    /// lines up; Continue Watching's have the title and the channel and seldom the views or the
    /// date, and the room for those stays empty under the channel. That room goes, with the
    /// stack's spacing beyond the gap and the text's descent below its last baseline. Where any
    /// card has the views or the date, only the spacing and the descent go: the details may then
    /// fill their room, and a gap a little wider is better than text against the buttons.
    /// - Parameters:
    ///   - videos: the rail's videos.
    ///   - stackSpacing: the spacing of the stack the rail and the buttons are in.
    ///   - emptyLine: the room a card keeps for the details it doesn't have, in points.
    ///   - descent: how far the details' font reaches below its baseline.
    static func pullUpOfRailAboveButtons(
        videos: [YouTubeVideo],
        stackSpacing: CGFloat,
        emptyLine: CGFloat,
        descent: CGFloat
    ) -> CGFloat {
        let hasOnlyChannel = videos.allSatisfy { $0.viewCountText == nil && $0.publishedText == nil }
        return max(0, stackSpacing - Self.categoryButtonsGap) + descent + (hasOnlyChannel ? emptyLine : 0)
    }
}

#if !os(watchOS)
    extension SettingsManager {
        /// Every part of Home, top to bottom, shown or not. A part the stored order does not name
        /// (one a later version added) goes to the end, and a name that is no part is dropped.
        var homeParts: [HomePart] {
            get {
                var parts: [HomePart] = []
                for part in self.homePartNames.compactMap(HomePart.init(rawValue:)) where !parts.contains(part) {
                    parts.append(part)
                }
                return parts + HomePart.allCases.filter { !parts.contains($0) }
            }
            set {
                self.homePartNames = newValue.map(\.rawValue)
            }
        }

        /// The parts of Home that are on screen, top to bottom.
        var shownHomeParts: [HomePart] {
            self.homeParts.filter { self.showsHomePart($0) }
        }

        func showsHomePart(_ part: HomePart) -> Bool {
            !self.hiddenHomePartNames.contains(part.rawValue)
        }

        /// Shows a part or leaves it out. The last part on screen stays: Home is never empty.
        func setShowsHomePart(_ part: HomePart, _ shows: Bool) {
            var hidden = self.hiddenHomePartNames.filter { $0 != part.rawValue }
            if !shows {
                guard self.shownHomeParts != [part] else { return }
                hidden.append(part.rawValue)
            }
            self.hiddenHomePartNames = hidden
        }

        /// Whether Home offers the categories as buttons, which ask for a category's videos when
        /// it is picked: Home then loads no topic's row up front (`YouTubeHomeViewModel`).
        var homeOffersCategoryButtons: Bool {
            self.homeCategoriesAsButtons && HomeLayout.offersButtons(parts: self.shownHomeParts)
        }
    }
#endif

// MARK: - HomeCategory

/// A category Home offers as a button: a shelf the feed came with, or one of its topics.
struct HomeCategory: Identifiable, Hashable {
    /// The identity of its rail among the feed's sections.
    let id: String
    let title: String
    /// What asks YouTube for a topic's videos. A category whose rail is loaded needs none.
    let continuation: String?

    /// The categories of a feed: the rails it has, then the topics whose rails are not loaded.
    static func all(sections: [YouTubeHomeSection], topics: [YouTubeHomeChip]) -> [HomeCategory] {
        var categories: [HomeCategory] = []
        var seen: Set<String> = []
        for section in sections where section.kind != .continueWatching && seen.insert(section.id).inserted {
            categories.append(HomeCategory(id: section.id, title: section.title, continuation: nil))
        }
        for topic in topics {
            // A topic's rail is named after it (`YouTubeHomeViewModel`).
            let id = "topic-\(topic.title)"
            if seen.insert(id).inserted {
                categories.append(HomeCategory(id: id, title: topic.title, continuation: topic.continuation))
            }
        }
        return categories
    }
}
