# ADR-0061: Per-channel audio track and captions

## Status

Accepted.

## Context

YouTube picks a video's audio track and captions itself. It plays an automatic or human dub in the
account's language when the video has one, and it turns captions on when the viewer once chose
"always show captions" or the video asks for them. Both choices apply to every channel alike.

The maintainer watches some channels dubbed and others in the original, wants captions in a set
language on some, and never wants captions on others. Picking the track again on every video is
the chore this removes.

## Decision

- `YouTubeChannelPlaybackPreferences` holds two choices per channel:
  - audio: Auto, Original, or a language;
  - captions: Auto, Off, or a language.

  Languages are base codes ("es"), so "es-419.3" and "a.es" both match "es".
- `YouTubeChannelPlaybackStore` saves them in UserDefaults (`youtube.channelPlaybackPreferences`),
  keyed by channel ID. A channel left at Auto for both isn't stored. Nothing leaves the Mac.
- `YouTubePlayerService` applies them once per video, after it has read the player's tracks
  (`refreshAudioAndSpeedOptions`, `refreshPlaybackOptions`) and knows the channel. The channel comes
  from the watch page's details, else the video card's `channelId`, and is applied again when
  details arrive after the tracks. A pick the user makes afterwards stands for that video.
- `YouTubeChannelTrackMatcher` picks the track:
  - Original is the track the player marks as the default.
  - A language prefers a human dub over an automatic one, and written captions over automatic
    ("a.") ones.
  - A language the video doesn't have leaves YouTube's choice in place. There is no fallback to
    auto-translated captions.
- Two places set the choices:
  - The channel page header has a globe button with Audio track and Closed captions submenus. It
    shows without an account too, since nothing is sent to YouTube. Its language list is a fixed set
    of common dub and caption languages, without Russian (ADR-0060), plus any saved language
    outside that set.
  - The player bar's audio track and captions menus end with **Use for This Channel**. It saves the
    playing track's language (Original for the default track, Off while captions are off) for the
    playing video's channel, or clears it back to Auto.

## Consequences

- A channel's choice applies only once the player has listed its tracks: the first second or two of
  a video can play YouTube's track before the switch, as a manual pick would.
- A preroll ad doesn't consume the audio choice: it waits for the content's own tracks.
- YouTube can still turn captions on later in a video (the C key, or a caption track arriving late).
  The captions menu follows the page (`syncCaptionState`), and the channel's choice isn't re-applied.
