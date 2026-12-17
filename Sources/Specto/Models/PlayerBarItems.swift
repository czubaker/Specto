import Foundation

private let barAreas: Set<PlayerBarArea> = [.leading, .center, .trailing]
/// Media details blocks are two lines tall, so they can't sit in the row
/// above the timeline.
private let blockAreas: Set<PlayerBarArea> = [.leading, .trailing]
/// Buttons that also work as items of YouTube's video settings (gear) menu.
private let everywhere: Set<PlayerBarArea> = barAreas.union([.settingsMenu])

// MARK: - MusicPlayerBarItem

/// Items of the YouTube Music player bar.
enum MusicPlayerBarItem: String, PlayerBarItemKind {
    case artwork
    case songInfo
    case like
    case dislike
    /// The song's YouTube Music link: the share picker, with Copy Link first.
    case share
    case mixTracks
    case airPlay
    case shuffle
    case previous
    case playPause
    case next
    case repeatMode
    case volume
    /// A volume slider on the bar itself, beside the Volume button's popover.
    case volumeSlider
    case lyrics
    case queue
    case video
    case miniPlayer
    case sleepTimer
    case space
    case flexibleSpace

    var title: String {
        switch self {
        case .artwork: String(localized: "Artwork")
        case .songInfo: String(localized: "Title and Artist")
        case .like: String(localized: "Like")
        case .dislike: String(localized: "Dislike")
        case .share: String(localized: "Share")
        case .mixTracks: String(localized: "Mix tracks")
        case .airPlay: String(localized: "AirPlay")
        case .shuffle: String(localized: "Shuffle")
        case .previous: String(localized: "Previous track")
        case .playPause: String(localized: "Play/Pause")
        case .next: String(localized: "Next track")
        case .repeatMode: String(localized: "Repeat")
        case .volume: String(localized: "Volume")
        case .volumeSlider: String(localized: "Volume Slider")
        case .lyrics: String(localized: "Lyrics")
        case .queue: String(localized: "Queue")
        case .video: String(localized: "Video")
        case .miniPlayer: String(localized: "Mini Player")
        case .sleepTimer: String(localized: "Sleep Timer")
        case .space: String(localized: "Space")
        case .flexibleSpace: String(localized: "Flexible Space")
        }
    }

    var systemImage: String {
        switch self {
        case .artwork: "photo"
        case .songInfo: "music.note"
        case .like: "hand.thumbsup"
        case .dislike: "hand.thumbsdown"
        case .share: "square.and.arrow.up"
        case .mixTracks: "list.number"
        case .airPlay: "airplayaudio"
        case .shuffle: "shuffle"
        case .previous: "backward.fill"
        case .playPause: "playpause.fill"
        case .next: "forward.fill"
        case .repeatMode: "repeat"
        case .volume: "speaker.wave.2.fill"
        case .volumeSlider: "speaker.wave.2"
        case .lyrics: "quote.bubble"
        case .queue: "list.bullet"
        case .video: "pip.enter"
        case .miniPlayer: "rectangle.inset.bottomright.filled"
        case .sleepTimer: "moon.zzz"
        case .space: "square.dashed"
        case .flexibleSpace: "arrow.left.and.right"
        }
    }

    var allowedAreas: Set<PlayerBarArea> {
        switch self {
        case .artwork, .songInfo: blockAreas
        default: barAreas
        }
    }

    var isRepeatable: Bool {
        self == .space || self == .flexibleSpace
    }

    var isDetailsBlock: Bool {
        self == .artwork || self == .songInfo
    }

    var isSlider: Bool {
        self == .volumeSlider
    }

    var category: PlayerBarItemCategory {
        switch self {
        case .artwork, .songInfo: .nowPlaying
        case .like, .dislike, .share: .library
        case .mixTracks, .airPlay, .shuffle, .previous, .playPause, .next, .repeatMode, .volume, .volumeSlider, .sleepTimer:
            .playback
        case .lyrics, .queue, .video, .miniPlayer: .panels
        case .space, .flexibleSpace: .spacing
        }
    }

    /// The bar as it shipped before it was customizable.
    static var standardLayout: [PlayerBarArea: [Self]] {
        [
            .leading: [.artwork, .songInfo, .like, .dislike],
            .center: [.mixTracks, .airPlay, .shuffle, .previous, .playPause, .next, .repeatMode, .volume],
            .trailing: [.lyrics, .queue, .video, .miniPlayer],
        ]
    }
}

// MARK: - YouTubePlayerBarItem

/// Items of the YouTube player bar.
enum YouTubePlayerBarItem: String, PlayerBarItemKind {
    case thumbnail
    case channelAvatar
    /// Two lines of text, each a detail of the user's choosing.
    case videoInfo
    /// The channel's avatar beside two lines of details.
    case channelInfo
    case subscribe
    /// Subscribe as a small icon button.
    case subscribeIcon
    case like
    case dislike
    case previousVideo
    /// 30 seconds back; the shorter and longer skips follow `nextVideo`.
    case skipBack
    case playPause
    /// 30 seconds forward.
    case skipForward
    case nextVideo
    case skipBack5
    case skipForward5
    case skipBack10
    case skipForward10
    case skipBack15
    case skipForward15
    case skipBack60
    case skipForward60
    case volume
    /// A volume slider on the bar itself, beside the Volume button's popover.
    case volumeSlider
    case fullView
    case watchLater
    case saveToPlaylist
    case share
    case airPlay
    case captions
    case settingsMenu
    case quality
    case playbackSpeed
    case audioTrack
    case floatOnTop
    case pictureInPicture
    /// Stops the video shrunk into the bar or popped out to a window
    /// (ADR-0073); hidden on its watch page.
    case closeVideo
    case queue
    case sleepTimer
    case space
    case flexibleSpace

    var title: String {
        switch self {
        case .thumbnail: String(localized: "Thumbnail")
        case .channelAvatar: String(localized: "Channel Avatar")
        case .videoInfo: String(localized: "Details")
        case .channelInfo: String(localized: "Avatar and Details")
        case .subscribe: String(localized: "Subscribe Button")
        case .subscribeIcon: String(localized: "Small Subscribe Button")
        case .like: String(localized: "Like")
        case .dislike: String(localized: "Dislike")
        case .previousVideo: String(localized: "Previous Video")
        case .skipBack: String(localized: "Back 30 seconds")
        case .playPause: String(localized: "Play/Pause")
        case .skipForward: String(localized: "Forward 30 seconds")
        case .nextVideo: String(localized: "Next Video")
        case .skipBack5: String(localized: "Back 5 seconds")
        case .skipForward5: String(localized: "Forward 5 seconds")
        case .skipBack10: String(localized: "Back 10 seconds")
        case .skipForward10: String(localized: "Forward 10 seconds")
        case .skipBack15: String(localized: "Back 15 seconds")
        case .skipForward15: String(localized: "Forward 15 seconds")
        case .skipBack60: String(localized: "Back 1 minute")
        case .skipForward60: String(localized: "Forward 1 minute")
        case .volume: String(localized: "Volume")
        case .volumeSlider: String(localized: "Volume Slider")
        case .fullView: String(localized: "Full view")
        case .watchLater: String(localized: "Watch Later")
        case .saveToPlaylist: String(localized: "Save to Playlist")
        case .share: String(localized: "Share")
        case .airPlay: String(localized: "AirPlay")
        case .captions: String(localized: "Closed captions")
        case .settingsMenu: String(localized: "Video settings")
        case .quality: String(localized: "Video quality")
        case .playbackSpeed: String(localized: "Playback speed")
        case .audioTrack: String(localized: "Audio track")
        case .floatOnTop: String(localized: "Float on Top")
        case .pictureInPicture:
            #if os(macOS)
                // Specto's own window; "Picture in Picture" is the system's (ADR-0085).
                String(localized: "Pop Out to a Window")
            #else
                String(localized: "Picture in Picture")
            #endif
        case .closeVideo: String(localized: "Close Video")
        case .queue: String(localized: "Queue")
        case .sleepTimer: String(localized: "Sleep Timer")
        case .space: String(localized: "Space")
        case .flexibleSpace: String(localized: "Flexible Space")
        }
    }

    var systemImage: String {
        switch self {
        case .thumbnail: "photo"
        case .channelAvatar: "person.crop.circle"
        case .videoInfo: "text.alignleft"
        case .channelInfo: "person.text.rectangle"
        case .subscribe: "person.badge.plus"
        case .subscribeIcon: "person.crop.circle.badge.plus"
        case .like: "hand.thumbsup"
        case .dislike: "hand.thumbsdown"
        case .previousVideo: "backward.end.fill"
        case .playPause: "playpause.fill"
        case .nextVideo: "forward.end.fill"
        case .skipBack, .skipForward, .skipBack5, .skipForward5, .skipBack10, .skipForward10,
             .skipBack15, .skipForward15, .skipBack60, .skipForward60:
            self.seekSymbol
        case .volume: "speaker.wave.2.fill"
        case .volumeSlider: "speaker.wave.2"
        case .fullView: "arrow.up.left.and.arrow.down.right"
        case .watchLater: "clock"
        case .saveToPlaylist: "text.badge.plus"
        case .share: "square.and.arrow.up"
        case .airPlay: "airplayvideo"
        case .captions: "captions.bubble"
        case .settingsMenu: "gearshape"
        case .quality: "sparkles.tv"
        case .playbackSpeed: "gauge.with.dots.needle.67percent"
        case .audioTrack: "waveform"
        case .floatOnTop: "pin"
        case .pictureInPicture: "pip.enter"
        case .closeVideo: "xmark"
        case .queue: "list.bullet"
        case .sleepTimer: "moon.zzz"
        case .space: "square.dashed"
        case .flexibleSpace: "arrow.left.and.right"
        }
    }

    var allowedAreas: Set<PlayerBarArea> {
        switch self {
        case .thumbnail, .channelAvatar, .videoInfo, .channelInfo, .subscribe:
            blockAreas
        case .floatOnTop:
            // Only the detached video window shows it, on its bar or in the
            // gear menu.
            barAreas.union([.settingsMenu])
        case .subscribeIcon, .volume, .volumeSlider, .settingsMenu, .space, .flexibleSpace:
            barAreas
        default:
            // The pickers and the plain buttons can also be items of the gear
            // menu.
            everywhere
        }
    }

    var isRepeatable: Bool {
        self == .space || self == .flexibleSpace
    }

    var isDetailsBlock: Bool {
        switch self {
        case .thumbnail, .videoInfo, .channelInfo, .subscribe: true
        default: false
        }
    }

    var isSlider: Bool {
        self == .volumeSlider
    }

    var category: PlayerBarItemCategory {
        switch self {
        case .thumbnail, .channelAvatar, .videoInfo, .channelInfo: .nowPlaying
        case .subscribe, .subscribeIcon, .like, .dislike, .watchLater, .saveToPlaylist, .share: .library
        case .previousVideo, .skipBack, .playPause, .skipForward, .nextVideo, .skipBack5, .skipForward5,
             .skipBack10, .skipForward10, .skipBack15, .skipForward15, .skipBack60, .skipForward60,
             .volume, .volumeSlider, .airPlay, .sleepTimer:
            .playback
        case .captions, .settingsMenu, .quality, .playbackSpeed, .audioTrack: .videoSettings
        case .fullView, .floatOnTop, .pictureInPicture, .closeVideo, .queue: .panels
        case .space, .flexibleSpace: .spacing
        }
    }

    /// The bar as it shipped before it was customizable.
    static var standardLayout: [PlayerBarArea: [Self]] {
        [
            .leading: [.thumbnail, .videoInfo, .like, .dislike],
            .center: [.skipBack, .playPause, .skipForward, .volume],
            .trailing: standardTrailing,
            .settingsMenu: [.audioTrack, .playbackSpeed, .quality],
        ]
    }

    private static var standardTrailing: [Self] {
        #if os(iOS)
            // The iPad's bar shares the video too, which its video page leaves to the bar
            // (`SettingsManager.addShareToSavedPlayerBarOnce`).
            [.fullView, .watchLater, .share, .airPlay, .captions, .settingsMenu, .floatOnTop, .pictureInPicture]
        #else
            [.fullView, .watchLater, .airPlay, .captions, .settingsMenu, .floatOnTop, .pictureInPicture]
        #endif
    }

    #if !os(watchOS)
        /// Whether Close Video shows: wherever the video plays but its watch page,
        /// where leaving the page is how it stops or shrinks. (The Watch has no such player.)
        static func showsCloseVideo(surfaceLocation: YouTubePlayerService.SurfaceLocation) -> Bool {
            surfaceLocation != .inline
        }
    #endif

    /// Whether the item is a details block whose two lines the user picks.
    var hasDetailLines: Bool {
        self == .videoInfo || self == .channelInfo
    }

    /// For a skip button, how many seconds it seeks and which way.
    var seek: (seconds: Int, isForward: Bool)? {
        switch self {
        case .skipBack5: (5, false)
        case .skipForward5: (5, true)
        case .skipBack10: (10, false)
        case .skipForward10: (10, true)
        case .skipBack15: (15, false)
        case .skipForward15: (15, true)
        case .skipBack: (30, false)
        case .skipForward: (30, true)
        case .skipBack60: (60, false)
        case .skipForward60: (60, true)
        default: nil
        }
    }

    /// The skip button's symbol: SF Symbols draws the seconds in the arrow.
    private var seekSymbol: String {
        guard let seek = self.seek else { return "goforward" }
        return "\(seek.isForward ? "goforward" : "gobackward").\(seek.seconds)"
    }
}
