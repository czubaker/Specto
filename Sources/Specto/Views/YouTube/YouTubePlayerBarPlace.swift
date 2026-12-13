// MARK: - YouTubePlayerBarPlace

/// Where a YouTube video goes when it plays away from its page in the iPhone and iPad app: into
/// the player bar's video slot where the window has the bar, otherwise into the mini player
/// (ADR-0078). One rule decides both whether the bar is shown and where the video goes, so a
/// video is never put away into a bar that isn't on screen.
///
/// The Mac doesn't use it: there, Settings → When Leaving a Video decides. It is compiled into
/// the Mac app as well so that its tests run with the others.
enum YouTubePlayerBarPlace {
    /// An iPad window of regular width has the bar. A compact one (Slide Over, a narrow Split View
    /// or window) and every iPhone, also held sideways, have the mini player: the bar's two sides
    /// and the room its timeline needs come to about 520 points, and Slide Over is 320.
    static func hasPlayerBar(isPad: Bool, isRegularWidth: Bool) -> Bool {
        isPad && isRegularWidth
    }

    /// Where a video put away from its page goes.
    static func awayLocation(hasPlayerBar: Bool) -> YouTubePlayerService.SurfaceLocation {
        hasPlayerBar ? .playerBar : .floating
    }

    /// What leaving a playing video's page does, for the bar's slot, which waits under the page
    /// while its video could come into it.
    static func leaveBehavior(hasPlayerBar: Bool) -> YouTubeLeaveVideoBehavior {
        hasPlayerBar ? .shrinkIntoPlayerBar : .popOutToWindow
    }

    /// Where a video already away from its page moves when the window gains or loses the bar, or
    /// nil where it stays: on its page, with nothing playing, or already in the right place.
    static func relocation(
        of location: YouTubePlayerService.SurfaceLocation,
        hasPlayerBar: Bool
    ) -> YouTubePlayerService.SurfaceLocation? {
        switch location {
        case .floating, .playerBar:
            let place = self.awayLocation(hasPlayerBar: hasPlayerBar)
            return place == location ? nil : place
        case .none, .inline:
            return nil
        }
    }
}

extension YouTubePlayerService {
    /// The video plays away from its page: in the mini player or in the player bar.
    var isAwayFromPage: Bool {
        self.surfaceLocation == .floating || self.surfaceLocation == .playerBar
    }

    /// The video's page was put away while its video is still the player's: the video goes on in
    /// the player bar where the window has it, else in the mini player.
    func putAwayFromPage(hasPlayerBar: Bool) {
        switch YouTubePlayerBarPlace.awayLocation(hasPlayerBar: hasPlayerBar) {
        case .playerBar:
            self.dockInPlayerBar()
        default:
            self.popOutToWindow()
        }
    }

    /// The window gained or lost the bar: a video playing away from its page goes along, from the
    /// bar into the mini player when the window narrows, and back when it widens.
    func followPlayerBarPlace(hasPlayerBar: Bool) {
        switch YouTubePlayerBarPlace.relocation(of: self.surfaceLocation, hasPlayerBar: hasPlayerBar) {
        case .playerBar:
            self.dockInPlayerBar()
        case .floating:
            self.popOutToWindow()
        default:
            break
        }
    }
}
