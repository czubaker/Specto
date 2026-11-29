// swiftlint:disable file_length

// MARK: - SingletonPlayerWebView Observer Script Extension

extension SingletonPlayerWebView {
    /// Returns a wall-clock timestamp with sub-millisecond precision when WebKit exposes it.
    /// Native intent fences use the same epoch, while `Date.now()` remains a safe fallback.
    nonisolated static var eventTimestampFunctionJS: String {
        """
        function __spectoEventTimestampMilliseconds() {
            const highResolutionTimestamp = typeof performance !== 'undefined'
                ? Number(performance.timeOrigin) + Number(performance.now())
                : Number.NaN;
            return Number.isFinite(highResolutionTimestamp)
                ? highResolutionTimestamp
                : Date.now();
        }
        """
    }

    /// Selects the authoritative playback clock for bridge state updates.
    /// The hidden player bar can lag or stop updating while its media element
    /// continues playing, so a ready media element wins over DOM attributes.
    nonisolated static var playbackClockFunctionJS: String {
        """
        function __spectoPlaybackClock(mediaElement, progressBar, hasReadyMedia) {
            const barProgress = progressBar
                ? Number(progressBar.getAttribute('value'))
                : Number.NaN;
            const barDuration = progressBar
                ? Number(progressBar.getAttribute('aria-valuemax'))
                : Number.NaN;
            const mediaProgress = mediaElement
                ? Number(mediaElement.currentTime)
                : Number.NaN;
            const mediaDuration = mediaElement
                ? Number(mediaElement.duration)
                : Number.NaN;

            return {
                progress: hasReadyMedia && Number.isFinite(mediaProgress)
                    ? mediaProgress
                    : (Number.isFinite(barProgress) ? barProgress : 0),
                duration: hasReadyMedia && Number.isFinite(mediaDuration) && mediaDuration > 0
                    ? mediaDuration
                    : (Number.isFinite(barDuration) && barDuration > 0 ? barDuration : 0)
            };
        }
        """
    }

    /// Pure occurrence-binding decisions shared by the observer and JS tests.
    nonisolated static var playbackOccurrenceFunctionJS: String {
        """
        function __spectoShouldBindMediaOccurrence(
            hasBoundOccurrence,
            sourceChanged,
            mediaTimeReset,
            identityChanged,
            transitionEvidence
        ) {
            return !hasBoundOccurrence
                || sourceChanged
                || (mediaTimeReset && !identityChanged)
                || (identityChanged && transitionEvidence);
        }

        function __spectoShouldAdvanceEndedOccurrence(endedMediaGeneration, mediaGeneration) {
            return endedMediaGeneration !== null
                && endedMediaGeneration === mediaGeneration;
        }
        """
    }

    /// Pure JS function used by the observer script's `canplay` handler.
    /// Exposed as a named function so unit tests can exercise the branching
    /// inside a `JSContext` without standing up a real `WKWebView`.
    nonisolated static var autoplayRecoveryFunctionJS: String {
        """
        function __spectoAttemptAutoplayRecovery(video, playBtn) {
            if (!window.__spectoAutoplayPending) return 'noop';
            if (window.__spectoPlaybackSuppressed) return 'suppressed';
            if (!video.paused) {
                window.__spectoAutoplayPending = false;
                window.__spectoAutoplayAttempts = 0;
                return 'noop';
            }

            const attempts = window.__spectoAutoplayAttempts || 0;
            if (attempts >= 5) {
                return 'exhausted';
            }
            window.__spectoAutoplayAttempts = attempts + 1;

            function scheduleRetry() {
                if (typeof setTimeout !== 'function' || window.__spectoAutoplayRetryScheduled) return;
                window.__spectoAutoplayRetryScheduled = true;
                setTimeout(() => {
                    window.__spectoAutoplayRetryScheduled = false;
                    const currentVideo = document.querySelector('video');
                    if (!window.__spectoAutoplayPending || !currentVideo || !currentVideo.paused) return;
                    __spectoAttemptAutoplayRecovery(currentVideo, null);
                }, 250);
            }

            if (playBtn) {
                playBtn.click();
                scheduleRetry();
                return 'clicked';
            }
            try {
                const playResult = video.play();
                if (playResult && typeof playResult.catch === 'function') {
                    playResult.catch(() => scheduleRetry());
                }
                scheduleRetry();
                return 'played';
            } catch (e) {
                scheduleRetry();
                return 'error';
            }
        }
        """
    }

    nonisolated static var mediaIdentityBindingDecisionFunctionJS: String {
        """
        function __spectoShouldBindMediaIdentity(
            sourceChanged,
            mediaTimeReset,
            identityCorrectionEvidence
        ) {
            return sourceChanged
                || mediaTimeReset
                || identityCorrectionEvidence;
        }
        """
    }

    nonisolated static var mediaTimingFunctionJS: String {
        """
        function __spectoMediaTiming(video, progressBar) {
            const rawDOMProgress = progressBar
                ? Number(progressBar.getAttribute('value') || 0) : 0;
            const rawDOMDuration = progressBar
                ? Number(progressBar.getAttribute('aria-valuemax') || 0) : 0;
            const domProgress = Number.isFinite(rawDOMProgress) ? rawDOMProgress : 0;
            const domDuration = Number.isFinite(rawDOMDuration) ? rawDOMDuration : 0;
            const progress = video && Number.isFinite(video.currentTime)
                ? video.currentTime : domProgress;
            const duration = video && Number.isFinite(video.duration) && video.duration > 0
                ? video.duration : domDuration;
            return { progress, duration };
        }
        """
    }

    nonisolated static var endedReplayGenerationFunctionJS: String {
        """
        function __spectoShouldAdvanceEndedReplay(endedMediaGeneration, mediaGeneration) {
            return endedMediaGeneration !== null
                && endedMediaGeneration === mediaGeneration;
        }
        """
    }

    nonisolated static var mediaOccurrenceAdvanceFunctionJS: String {
        """
        window.__spectoAdvanceMediaOccurrenceGeneration = function() {
            mediaGeneration += 1;
            const video = document.querySelector('video');
            if (video) {
                video.__spectoMediaGeneration = mediaGeneration;
                video.__spectoEndedOccurrenceGeneration = null;
                video.__spectoEndedReported = false;
            }
            return true;
        };
        """
    }

    nonisolated static var mediaIdentityCorrectionWindowFunctionJS: String {
        """
        function __spectoShouldOpenMediaIdentityCorrectionWindow(
            videoId,
            mediaVideoId,
            sourceChanged,
            mediaTimeReset
        ) {
            return !!videoId
                && videoId === mediaVideoId
                && (sourceChanged || mediaTimeReset);
        }
        function __spectoIsMediaIdentityCorrectionWindowActive(deadline, now) {
            return deadline > now;
        }
        function __spectoShouldCommitMediaIdentityCorrection(deadline, now) {
            return deadline > 0 && now >= deadline;
        }
        function __spectoShouldResolveLateMediaIdentityRefresh(
            needsRefresh,
            videoId,
            mediaVideoId
        ) {
            return needsRefresh && !!videoId && videoId !== mediaVideoId;
        }
        """
    }

    /// Locates YouTube Music's player bar and its parts. The legacy `ytmusic-player-bar`
    /// and the redesigned `ytmusic-miniplayer` both mount in the app's `player-bar` slot;
    /// the redesigned player page also renders an unslotted miniplayer, so every lookup
    /// stays scoped to the slotted bar.
    nonisolated static var playerBarLookupFunctionJS: String {
        """
        const __spectoPlayerBarSelectors = {
            title: '.ytmusic-player-bar.title, .ytmusicTrackInfoTitle',
            byline: '.ytmusic-player-bar.byline, .ytmusicTrackInfoByline',
            thumbnail: '.ytmusic-player-bar .thumbnail img, ytmusic-player-bar .image, img.ytmusicTrackInfoThumbnail',
            playPause: '.play-pause-button.ytmusic-player-bar, .ytmusicPlayerControlsPlayPauseButton button',
            next: '.next-button.ytmusic-player-bar, .ytmusicPlayerControlsNextButton button',
            previous: '.previous-button.ytmusic-player-bar, .ytmusicPlayerControlsPreviousButton button',
            menu: '.middle-controls-buttons.ytmusic-player-bar ytmusic-menu-renderer button, '
                + '.ytMusicMiniPlayerMenuButton button',
            likeRenderer: 'ytmusic-like-button-renderer',
            likeButton: 'like-button-view-model button',
            dislikeButton: 'dislike-button-view-model button'
        };
        function __spectoPlayerBar() {
            return document.querySelector('[slot="player-bar"]');
        }
        function __spectoPlayerBarElement(name, playerBar = __spectoPlayerBar()) {
            return playerBar ? playerBar.querySelector(__spectoPlayerBarSelectors[name]) : null;
        }
        """
    }

    /// Observer script for playback state.
    nonisolated static var observerScript: String {
        """
        (function() {
            'use strict';
            const bridge = window.webkit.messageHandlers.singletonPlayer;
            \(eventTimestampFunctionJS)
            const observerEpoch = (window.performance && performance.timeOrigin)
                ? performance.timeOrigin : Date.now();
            const documentID = Number(window.__spectoDocumentID || 0);
            \(autoplayRecoveryFunctionJS)
            window.__spectoAttemptAutoplayRecovery = __spectoAttemptAutoplayRecovery;
            \(mediaIdentityBindingDecisionFunctionJS)
            \(mediaTimingFunctionJS)
            \(endedReplayGenerationFunctionJS)
            \(mediaOccurrenceAdvanceFunctionJS)
            \(mediaIdentityCorrectionWindowFunctionJS)
            \(playbackClockFunctionJS)
            \(playbackOccurrenceFunctionJS)
            \(playerBarLookupFunctionJS)
            let lastTitle = '';
            let lastArtist = '';
            let lastVideoId = '';
            let mediaVideoId = '';
            let mediaSource = '';
            let mediaGeneration = 0;
            let lastMediaCurrentTime = 0;
            let mediaIdentityUncertain = false;
            let mediaIdentityTransitionFromVideoId = '';
            let mediaIdentityIsInitialBinding = false;
            let mediaIdentityCorrectionDeadline = 0;
            let mediaIdentityCorrectionShouldAdvanceGeneration = false;
            let mediaIdentityNeedsRefresh = false;
            let endedMediaGeneration = null;
            let isPollingActive = false;
            let pollIntervalId = null;
            let lastUpdateTime = 0;
            let trailingUpdateTimeoutId = null;
            let lastAirPlayVideo;
            let lastAirPlayConnected;
            const UPDATE_THROTTLE_MS = 500; // Throttle updates to max 2/sec
            const POLL_INTERVAL_MS = 1000; // Poll at 1Hz during playback (reduced from 250ms)
            const TRACK_ENDED_IDENTITY_RETRY_INTERVAL_MS = 100;
            const TRACK_ENDED_IDENTITY_RETRY_WINDOW_MS = 5000;
            \(PlaybackAdDetectionScript.detection)
            \(PlaybackAdDetectionScript.observation)
            const refreshAdObserver = observeAdStateChanges(() => sendUpdate(true));

            // Volume enforcement: track target volume set by Swift
            // Don't set a default - only enforce when explicitly set by Swift
            // window.__spectoTargetVolume is set by volume init script at document start
            let isEnforcingVolume = false; // Prevent feedback loops

            // Reusable 3-way volume enforcement (video element + YouTube APIs)
            function enforceVolumeNow() {
                const targetVol = window.__spectoTargetVolume;
                const v = document.querySelector('video');
                if (!v || typeof targetVol !== 'number' || Math.abs(v.volume - targetVol) <= 0.01) return;
                isEnforcingVolume = true;
                v.volume = targetVol;
                const ytVol = Math.round(targetVol * 100);
                const p = document.querySelector('ytmusic-player');
                if (p && p.playerApi) p.playerApi.setVolume(ytVol);
                const mp = document.getElementById('movie_player');
                if (mp && mp.setVolume) mp.setVolume(ytVol);
                setTimeout(() => { isEnforcingVolume = false; }, 50);
            }

            function sendAirPlayStatus() {
                const video = document.querySelector('video');
                const isConnected = !!(video && video.webkitCurrentPlaybackTargetIsWireless);
                if (video === lastAirPlayVideo && isConnected === lastAirPlayConnected) return;
                lastAirPlayVideo = video;
                lastAirPlayConnected = isConnected;
                bridge.postMessage({
                    type: 'AIRPLAY_STATUS',
                    observerEpoch: observerEpoch,
                    documentID: documentID,
                    documentGeneration: window.__spectoDocumentGeneration,
                    isConnected: isConnected
                });
            }

            function waitForPlayerBar() {
                const playerBar = __spectoPlayerBar();
                if (playerBar) {
                    setupObserver(playerBar);
                    return;
                }
                setTimeout(waitForPlayerBar, 500);
            }

            function setupVideoListeners() {
                // Watch for video element to attach play/pause listeners
                function attachVideoListeners() {
                    refreshAdObserver();
                    const video = document.querySelector('video');
                    sendAirPlayStatus();
                    if (!video) {
                        setTimeout(attachVideoListeners, 500);
                        return;
                    }
                    if (video.__spectoListenersAttached) return;
                    video.__spectoListenersAttached = true;

                    // If metadata is already loaded, establish the current media
                    // immediately. Otherwise the first `loadedmetadata` event owns
                    // the initial bind and must not look like a second transition.
                    if (video.readyState >= 1) {
                        bindMediaIdentity(video, true, false);
                    }

                    function handlePlaybackStarted() {
                        if (__spectoShouldAdvanceEndedReplay(
                            endedMediaGeneration,
                            mediaGeneration
                        )) {
                            window.__spectoAdvanceMediaOccurrenceGeneration();
                        }
                        endedMediaGeneration = null;
                        startPolling();
                    }
                    video.addEventListener('play', handlePlaybackStarted);
                    video.addEventListener('playing', handlePlaybackStarted);
                    // Enforce volume on playing event to catch all track changes
                    // (auto-advance, SPA navigation, button clicks)
                    video.addEventListener('playing', () => {
                        confirmMediaIdentityOnPlaying(video);
                        bindMediaIdentity(video, false, false);
                        if (window.__spectoBlockAutoplay) {
                            try { video.pause(); } catch (_) {}
                            return;
                        }
                        window.__spectoAutoplayPending = false;
                        window.__spectoAutoplayAttempts = 0;
                        window.__spectoAutoplayRetryScheduled = false;
                        enforceVolumeNow();
                        restartLyricsPoll(false);
                    });
                    video.addEventListener('pause', stopPolling);
                    video.addEventListener('play', () => {
                        if (window.__spectoPlaybackSuppressed) video.pause();
                    });
                    video.addEventListener('ended', () => {
                        if (video !== document.querySelector('video')) return;
                        if (!video.ended) return;
                        if (video.__spectoEndedReported) return;
                        video.__spectoEndedReported = true;
                        const occurrenceGeneration = video.__spectoMediaGeneration || mediaGeneration;
                        endedMediaGeneration = occurrenceGeneration;
                        video.__spectoEndedOccurrenceGeneration = occurrenceGeneration;
                        const endedPayload = trackEndedPayload(video);
                        if (!endedPayload) return;
                        sendTrackEnded(endedPayload);
                        if (endedPayload.mediaIdentityUncertain) {
                            const identityRetryDeadline = Date.now()
                                + TRACK_ENDED_IDENTITY_RETRY_WINDOW_MS;
                            setTimeout(
                                () => retryTrackEnded(video, endedPayload, identityRetryDeadline),
                                16
                            );
                        } else {
                            setTimeout(() => retryTrackEnded(video, endedPayload), 16);
                            setTimeout(() => retryTrackEnded(video, endedPayload), 100);
                        }
                        stopPolling();
                    });
                    video.addEventListener('waiting', () => sendUpdate(true)); // Buffer state
                    video.addEventListener('seeked', () => {
                        sendUpdate(true); // Seek completed
                        restartLyricsPoll(true);
                    });
                    // Media events keep advancing when hidden-page JavaScript
                    // timers are throttled, so use them as the primary progress
                    // heartbeat and retain the interval only as a fallback.
                    video.addEventListener('timeupdate', () => sendUpdate());

                    // AirPlay state tracking
                    video.addEventListener('webkitcurrentplaybacktargetiswirelesschanged', () => {
                        if (video !== document.querySelector('video')) return;
                        sendAirPlayStatus();
                    });

                    // Volume enforcement: immediately revert external volume changes
                    // No debounce — the isEnforcingVolume flag prevents feedback loops.
                    // A debounce allowed YouTube's rapid-fire init events to keep pushing
                    // enforcement later, leaving wrong volume audible for 1-2 seconds.
                    video.addEventListener('volumechange', () => {
                        if (isEnforcingVolume) return;
                        if (window.__spectoIsSettingVolume) return;
                        enforceVolumeNow();
                    });

                    // Enforce volume at media lifecycle events where YouTube resets volume.
                    // YouTube's player often restores its stored volume at these points.
                    video.addEventListener('loadedmetadata', () => {
                        bindMediaIdentity(video, true, true);
                        enforceVolumeNow();
                        sendUpdate(true);
                    });
                    video.addEventListener('loadeddata', () => enforceVolumeNow());
                    function recoverAutoplayIfNeeded() {
                        bindMediaIdentity(video, false, false);
                        enforceVolumeNow();
                        if (window.__spectoBlockAutoplay) {
                            try { video.pause(); } catch (_) {}
                            return;
                        }
                        // Autoplay recovery: YTM sometimes leaves the video paused
                        // after navigation even with the WebKit autoplay allowance.
                        __spectoAttemptAutoplayRecovery(video, __spectoPlayerBarElement('playPause'));
                    }

                    video.addEventListener('canplay', recoverAutoplayIfNeeded);

                    // Apply target volume immediately when video element is first detected
                    enforceVolumeNow();

                    // If the media was already ready before this listener attached,
                    // there may not be another `canplay` event to drive recovery.
                    if (video.readyState >= 3) {
                        recoverAutoplayIfNeeded();
                    }

                    // Startup enforcement burst: YouTube may reset volume up to ~2s after
                    // playback starts (via internal player init, quality switching, etc.).
                    // Enforce every 200ms for the first 3 seconds to catch delayed resets.
                    let burstCount = 0;
                    const burstInterval = setInterval(() => {
                        enforceVolumeNow();
                        if (++burstCount >= 15) clearInterval(burstInterval);
                    }, 200);

                    // Start polling if already playing
                    if (!video.paused) {
                        startPolling();
                    }
                }
                attachVideoListeners();

                // Also watch for video element replacement (YouTube may recreate it)
                const videoObserver = new MutationObserver(() => {
                    refreshAdObserver();
                    sendAirPlayStatus();
                    const video = document.querySelector('video');
                    if (video && !video.__spectoListenersAttached) {
                        attachVideoListeners();
                    }
                });
                videoObserver.observe(document.body, { childList: true, subtree: true });
            }

            function currentPlayerData() {
                const player = document.querySelector('ytmusic-player');
                if (player && player.playerApi && typeof player.playerApi.getVideoData === 'function') {
                    const data = player.playerApi.getVideoData();
                    if (data && typeof data === 'object') return data;
                }

                const moviePlayer = document.getElementById('movie_player');
                if (moviePlayer && typeof moviePlayer.getVideoData === 'function') {
                    const data = moviePlayer.getVideoData();
                    if (data && typeof data === 'object') return data;
                }

                return null;
            }

            function currentVideoId() {
                const playerData = currentPlayerData();
                if (playerData) {
                    const playerVideoId = playerData.video_id || playerData.videoId || '';
                    if (playerVideoId) return playerVideoId;
                }

                try {
                    const url = new URL(window.location.href);
                    return url.searchParams.get('v') || '';
                } catch (e) {
                    return '';
                }
            }

            function bindMediaIdentity(video, force, transitionEvidence) {
                if (!video || video !== document.querySelector('video')) return false;
                const videoId = currentVideoId();
                const source = video.currentSrc || video.src || '';
                const currentTime = Number.isFinite(video.currentTime) ? video.currentTime : 0;
                const hasBoundOccurrence = mediaGeneration > 0;
                const isReplacementElement = hasBoundOccurrence && !video.__spectoMediaGeneration;
                const previousMediaVideoId = mediaVideoId;
                const sourceChanged = hasBoundOccurrence
                    && (isReplacementElement || source !== mediaSource);
                const mediaTimeReset = hasBoundOccurrence && currentTime + 2 < lastMediaCurrentTime;
                const identityChanged = !!videoId && videoId !== mediaVideoId;

                if (__spectoShouldOpenMediaIdentityCorrectionWindow(
                    videoId,
                    mediaVideoId,
                    sourceChanged,
                    mediaTimeReset
                ) && !mediaIdentityIsInitialBinding) {
                    mediaIdentityCorrectionDeadline = Date.now() + 5000;
                    mediaIdentityCorrectionShouldAdvanceGeneration =
                        mediaIdentityCorrectionShouldAdvanceGeneration || mediaTimeReset;
                    mediaIdentityNeedsRefresh = true;
                    mediaSource = source;
                    lastMediaCurrentTime = currentTime;
                    mediaIdentityUncertain = false;
                    mediaIdentityTransitionFromVideoId = '';
                    return false;
                }

                const hasPendingEndedOccurrence = video.ended
                    && video.__spectoEndedOccurrenceGeneration !== null;
                const resolvesDeferredIdentityRefresh = identityChanged && mediaIdentityNeedsRefresh;
                const shouldBind = !hasPendingEndedOccurrence && (
                    __spectoShouldBindMediaOccurrence(
                        hasBoundOccurrence,
                        sourceChanged,
                        mediaTimeReset,
                        identityChanged,
                        transitionEvidence === true || resolvesDeferredIdentityRefresh
                    ) || (force === true && !hasBoundOccurrence)
                );
                if (!shouldBind) {
                    if (videoId && (!mediaVideoId || (identityChanged && mediaIdentityNeedsRefresh))) {
                        mediaVideoId = videoId;
                        video.__spectoBoundVideoId = videoId;
                        video.__spectoBoundMediaSource = source;
                        mediaIdentityNeedsRefresh = false;
                        mediaIdentityUncertain = false;
                        mediaIdentityTransitionFromVideoId = '';
                        mediaIdentityIsInitialBinding = false;
                    }
                    if (!identityChanged) {
                        lastMediaCurrentTime = currentTime;
                    }
                    return false;
                }

                mediaGeneration += 1;
                mediaVideoId = videoId;
                mediaSource = source;
                lastMediaCurrentTime = currentTime;
                mediaIdentityIsInitialBinding = !previousMediaVideoId && !videoId;
                mediaIdentityTransitionFromVideoId = previousMediaVideoId || videoId;
                mediaIdentityUncertain = !videoId || mediaIdentityIsInitialBinding;
                const shouldPreserveIdentityRefresh = mediaTimeReset
                    && !isReplacementElement
                    && !sourceChanged;
                mediaIdentityNeedsRefresh = (
                    shouldPreserveIdentityRefresh && mediaIdentityNeedsRefresh
                ) || (
                    (isReplacementElement || sourceChanged)
                    && (!videoId || videoId === previousMediaVideoId)
                );
                if (!mediaIdentityUncertain) {
                    mediaIdentityTransitionFromVideoId = '';
                    mediaIdentityIsInitialBinding = false;
                }
                if (videoId && videoId !== previousMediaVideoId) {
                    mediaIdentityCorrectionDeadline = 0;
                    mediaIdentityCorrectionShouldAdvanceGeneration = false;
                    mediaIdentityNeedsRefresh = false;
                }
                video.__spectoBoundVideoId = videoId;
                video.__spectoBoundMediaSource = source;
                video.__spectoMediaGeneration = mediaGeneration;
                video.__spectoEndedOccurrenceGeneration = null;
                video.__spectoEndedReported = false;
                return true;
            }

            function confirmMediaIdentityOnPlaying(video) {
                if (!mediaIdentityUncertain) return;
                const videoId = currentVideoId();
                if (!videoId) return;
                if (mediaIdentityIsInitialBinding || videoId !== mediaIdentityTransitionFromVideoId) {
                    bindMediaIdentity(video, true, false);
                }
            }

            window.__spectoAdvanceMediaGeneration = function() {
                const video = document.querySelector('video');
                if (!video) return false;
                window.__spectoAdvanceMediaOccurrenceGeneration();
                mediaVideoId = currentVideoId();
                mediaSource = video.currentSrc || video.src || '';
                mediaIdentityUncertain = !mediaVideoId;
                mediaIdentityTransitionFromVideoId = '';
                mediaIdentityIsInitialBinding = false;
                mediaIdentityCorrectionDeadline = 0;
                mediaIdentityCorrectionShouldAdvanceGeneration = false;
                mediaIdentityNeedsRefresh = false;
                video.__spectoBoundVideoId = mediaVideoId;
                video.__spectoBoundMediaSource = mediaSource;
                sendUpdate(true);
                return true;
            };

            function commitExpiredMediaIdentityCorrection() {
                if (!__spectoShouldCommitMediaIdentityCorrection(
                    mediaIdentityCorrectionDeadline,
                    Date.now()
                )) return;
                if (mediaIdentityCorrectionShouldAdvanceGeneration) {
                    window.__spectoAdvanceMediaOccurrenceGeneration();
                }
                const video = document.querySelector('video');
                if (video && video.__spectoMediaGeneration === mediaGeneration
                    && video.__spectoBoundVideoId === mediaVideoId) {
                    video.__spectoBoundMediaSource = mediaSource;
                }
                mediaIdentityCorrectionDeadline = 0;
                mediaIdentityCorrectionShouldAdvanceGeneration = false;
            }

            let lyricsPollTimeoutId = null;
            let lyricsPollActive = false;
            let lyricsLineRanges = [];
            let lastLyricsBucket = null;
            const LYRICS_MAX_POLL_INTERVAL_MS = 250;
            const LYRICS_MIN_POLL_INTERVAL_MS = 50;

            function currentLyricsBucket(timeMs) {
                if (!Array.isArray(lyricsLineRanges) || lyricsLineRanges.length === 0) {
                    return { lineIndex: -1, bucket: -1, nextBoundaryMs: null };
                }
                for (let index = 0; index < lyricsLineRanges.length; index += 1) {
                    const range = lyricsLineRanges[index];
                    if (timeMs >= range.startMs && timeMs < range.endMs) {
                        return { lineIndex: index, bucket: index, nextBoundaryMs: range.endMs };
                    }
                    if (timeMs < range.startMs) {
                        return { lineIndex: -1, bucket: -(index + 1), nextBoundaryMs: range.startMs };
                    }
                }
                return { lineIndex: -1, bucket: -(lyricsLineRanges.length + 1), nextBoundaryMs: null };
            }

            function sendLyricsLineUpdate(force) {
                const v = document.querySelector('video');
                if (!v) return null;
                const timeMs = Math.floor((v.currentTime || 0) * 1000);
                const bucket = currentLyricsBucket(timeMs);
                if (!force && bucket.bucket === lastLyricsBucket) return bucket;
                lastLyricsBucket = bucket.bucket;
                bridge.postMessage({
                    type: 'LYRICS_LINE',
                    observerEpoch: observerEpoch,
                    documentID: documentID,
                    documentGeneration: window.__spectoDocumentGeneration,
                    nativePlaybackGeneration: window.__spectoNativePlaybackGeneration || 0,
                    lineIndex: bucket.lineIndex,
                    bucket: bucket.bucket,
                    timeMs: timeMs,
                    isAd: isAdShowing()
                });
                return bucket;
            }

            function scheduleNextLyricsPoll(bucket) {
                if (!lyricsPollActive || lyricsPollTimeoutId) return;
                const v = document.querySelector('video');
                const timeMs = v ? Math.floor((v.currentTime || 0) * 1000) : 0;
                const nextBoundaryMs = bucket && typeof bucket.nextBoundaryMs === 'number'
                    ? bucket.nextBoundaryMs
                    : null;
                const boundaryDelay = nextBoundaryMs === null
                    ? null
                    : nextBoundaryMs - timeMs + 1;
                const minBoundaryDelay = v && (v.paused || v.playbackRate === 0)
                    ? LYRICS_MIN_POLL_INTERVAL_MS
                    : 0;
                const delay = boundaryDelay === null
                    ? LYRICS_MAX_POLL_INTERVAL_MS
                    : Math.max(minBoundaryDelay, Math.min(LYRICS_MAX_POLL_INTERVAL_MS, boundaryDelay));
                lyricsPollTimeoutId = setTimeout(() => {
                    lyricsPollTimeoutId = null;
                    const nextBucket = sendLyricsLineUpdate(false);
                    scheduleNextLyricsPoll(nextBucket);
                }, delay);
            }


            function restartLyricsPoll(force) {
                if (!lyricsPollActive) return;
                if (lyricsPollTimeoutId) {
                    clearTimeout(lyricsPollTimeoutId);
                    lyricsPollTimeoutId = null;
                }
                const bucket = sendLyricsLineUpdate(force);
                scheduleNextLyricsPoll(bucket);
            }

            window.startLyricsPoll = function(lineRanges) {
                lyricsPollActive = true;
                if (lyricsPollTimeoutId) {
                    clearTimeout(lyricsPollTimeoutId);
                    lyricsPollTimeoutId = null;
                }
                const nextRanges = Array.isArray(lineRanges) ? lineRanges : [];
                lyricsLineRanges.length = 0;
                nextRanges.forEach(range => {
                    if (!range || typeof range.startMs !== 'number' || typeof range.endMs !== 'number') return;
                    if (!isFinite(range.startMs) || !isFinite(range.endMs)) return;
                    lyricsLineRanges.push({ startMs: range.startMs, endMs: range.endMs });
                });
                lastLyricsBucket = null;
                const bucket = sendLyricsLineUpdate(true);
                scheduleNextLyricsPoll(bucket);
            };

            window.stopLyricsPoll = function() {
                lyricsPollActive = false;
                if (lyricsPollTimeoutId) {
                    clearTimeout(lyricsPollTimeoutId);
                    lyricsPollTimeoutId = null;
                }
                lastLyricsBucket = null;
            };

            function startPolling() {
                if (isPollingActive) return;
                isPollingActive = true;

                // Don't apply volume here - let volume enforcement handle it
                // Applying volume on every startPolling causes volume jumps

                sendUpdate(true); // Immediate update
                // Poll at 1Hz during playback for progress updates (reduced CPU usage)
                pollIntervalId = setInterval(sendUpdate, POLL_INTERVAL_MS);
            }

            function stopPolling() {
                isPollingActive = false;
                if (pollIntervalId) {
                    clearInterval(pollIntervalId);
                    pollIntervalId = null;
                }
                sendUpdate(true); // Final state update
            }

            function setupObserver(playerBar) {
                // Debounced mutation observer - only triggers on significant changes
                let mutationTimeout = null;
                const observer = new MutationObserver(() => {
                    if (mutationTimeout) return;
                    mutationTimeout = setTimeout(() => {
                        mutationTimeout = null;
                        sendUpdate();
                    }, 100);
                });
                observer.observe(playerBar, {
                    attributes: true, characterData: true,
                    childList: true, subtree: true,
                    attributeFilter: ['title', 'aria-label', 'like-status', 'aria-pressed', 'value', 'aria-valuemax']
                });
                sendUpdate(true);
            }

            function trackEndedPayload(video) {
                if (!video || video !== document.querySelector('video') || !video.ended) return null;
                commitExpiredMediaIdentityCorrection();
                const occurrenceGeneration = video.__spectoEndedOccurrenceGeneration
                    || video.__spectoMediaGeneration
                    || mediaGeneration;
                const endedVideoId = mediaIdentityUncertain
                    ? ''
                    : (video.__spectoBoundVideoId || lastVideoId || currentVideoId() || mediaVideoId);
                return {
                    type: 'TRACK_ENDED',
                    documentGeneration: window.__spectoDocumentGeneration,
                    nativePlaybackGeneration: window.__spectoNativePlaybackGeneration || 0,
                    eventIssuedAtMilliseconds: __spectoEventTimestampMilliseconds(),
                    observerEpoch: observerEpoch,
                    documentID: documentID,
                    videoId: endedVideoId,
                    mediaGeneration: occurrenceGeneration,
                    mediaIdentityUncertain: mediaIdentityUncertain,
                    isAd: isAdShowing()
                };
            }

            function sendTrackEnded(payload) {
                bridge.postMessage(payload);
            }

            function retryTrackEnded(video, payload, identityRetryDeadline = 0) {
                if (!video || video !== document.querySelector('video') || !video.ended) return;
                if (video.__spectoEndedOccurrenceGeneration !== payload.mediaGeneration) return;
                if (!payload.mediaIdentityUncertain) {
                    sendTrackEnded(payload);
                    return;
                }
                const retryNow = Date.now();
                const retryIdentityUncertain = mediaIdentityUncertain;
                if (retryIdentityUncertain) {
                    if (retryNow >= identityRetryDeadline) {
                        if (!payload.isAd) {
                            sendTrackEnded(Object.assign({}, payload, {
                                type: 'TRACK_ENDED_IDENTITY_DEADLINE',
                                identityDisposition: 'deadlineFallback',
                                mediaVideoId: ''
                            }));
                        }
                        return;
                    }
                    const remainingRetryWindow = identityRetryDeadline - retryNow;
                    setTimeout(
                        () => retryTrackEnded(video, payload, identityRetryDeadline),
                        Math.min(
                            TRACK_ENDED_IDENTITY_RETRY_INTERVAL_MS,
                            remainingRetryWindow
                        )
                    );
                    return;
                }
                const retryVideoId = video.__spectoBoundVideoId || lastVideoId || currentVideoId() || mediaVideoId;
                sendTrackEnded(Object.assign({}, payload, {
                    videoId: retryVideoId,
                    mediaIdentityUncertain: false
                }));
            }

            function sendUpdate(force = false) {
                // Throttle non-forced updates across polling and mutation paths.
                // If an update is skipped, keep one trailing send so paused/setup
                // mutations that are not followed by a polling tick still reach Swift.
                const now = __spectoEventTimestampMilliseconds();
                if (!force) {
                    const elapsed = now - lastUpdateTime;
                    if (elapsed < UPDATE_THROTTLE_MS) {
                        if (!trailingUpdateTimeoutId) {
                            trailingUpdateTimeoutId = setTimeout(() => {
                                trailingUpdateTimeoutId = null;
                                sendUpdate(true);
                            }, UPDATE_THROTTLE_MS - elapsed);
                        }
                        return;
                    }
                } else if (trailingUpdateTimeoutId) {
                    clearTimeout(trailingUpdateTimeoutId);
                    trailingUpdateTimeoutId = null;
                }
                lastUpdateTime = now;

                try {
                    // Use video element's paused property for language-agnostic detection
                    // Previously checked button title/aria-label which fails for non-English locales
                    const video = document.querySelector('video');
                    let isPlaying = video ? !video.paused : false;

                    const progressBar = document.querySelector('#progress-bar');
                    const mediaTiming = __spectoMediaTiming(video, progressBar);

                    // Extract track metadata
                    const playerBar = __spectoPlayerBar();
                    const titleEl = __spectoPlayerBarElement('title', playerBar);
                    const artistEl = __spectoPlayerBarElement('byline', playerBar);
                    const thumbEl = __spectoPlayerBarElement('thumbnail', playerBar);

                    const playerData = currentPlayerData();
                    const mediaElement = document.querySelector('video');
                    const hasReadyMedia = !!(
                        mediaElement
                        && mediaElement.currentSrc
                        && mediaElement.readyState >= 1
                    );
                    const playbackClock = __spectoPlaybackClock(
                        mediaElement,
                        progressBar,
                        hasReadyMedia
                    );
                    const playerTitle = playerData && typeof playerData.title === 'string'
                        ? playerData.title.trim()
                        : '';
                    const playerArtist = playerData && typeof playerData.author === 'string'
                        ? playerData.author.trim()
                        : '';

                    const barTitle = titleEl ? titleEl.textContent.trim() : '';
                    let title = barTitle;
                    const domArtist = artistEl ? artistEl.textContent.trim() : '';
                    const artist = playerArtist || domArtist;
                    const videoId = currentVideoId();
                    commitExpiredMediaIdentityCorrection();
                    if (video && videoId && videoId !== mediaVideoId) {
                        const mediaTime = Number.isFinite(video.currentTime) ? video.currentTime : 0;
                        const source = video.currentSrc || video.src || '';
                        const mediaTimeReset = mediaTime + 2 < lastMediaCurrentTime;
                        const initialEmptyIdentityResolved = mediaIdentityUncertain
                            && mediaIdentityIsInitialBinding
                            && !mediaVideoId
                            && !!videoId;
                        const transitionIdentityResolved = mediaIdentityUncertain
                            && !mediaIdentityIsInitialBinding
                            && !!mediaIdentityTransitionFromVideoId
                            && videoId !== mediaIdentityTransitionFromVideoId;
                        const lateIdentityRefreshResolved =
                            __spectoShouldResolveLateMediaIdentityRefresh(
                                mediaIdentityNeedsRefresh,
                                videoId,
                                mediaVideoId
                            );
                        const identityCorrectionEvidence = initialEmptyIdentityResolved
                            || transitionIdentityResolved
                            || lateIdentityRefreshResolved
                            || __spectoIsMediaIdentityCorrectionWindowActive(
                                mediaIdentityCorrectionDeadline,
                                Date.now()
                            );
                        const sourceChanged = source !== mediaSource;
                        if (__spectoShouldBindMediaIdentity(
                            sourceChanged,
                            mediaTimeReset,
                            identityCorrectionEvidence
                        )) {
                            bindMediaIdentity(
                                video,
                                true,
                                sourceChanged || identityCorrectionEvidence
                            );
                        }
                    }
                    if (video && videoId && videoId === mediaVideoId) {
                        lastMediaCurrentTime = Number.isFinite(video.currentTime) ? video.currentTime : 0;
                    }
                    const isAd = isAdShowing();
                    if (video && window.__spectoResumeAdOnly && !isAd) {
                        window.__spectoResumeAdOnly = false;
                        window.__spectoPlaybackSuppressed = true;
                        \(WebPlaybackAudioOutput.stopScript)
                        video.pause();
                        isPlaying = false;
                    }
                    let thumbnailUrl = '';

                    // Prefer player API title metadata when the DOM appears to be lagging behind the actual video.
                    // Artist selection already prefers the structured author, which is locale-independent and
                    // excludes volatile DOM byline metadata such as localized view counts.
                    if (playerTitle && title && playerTitle !== title) {
                        title = playerTitle;
                    } else {
                        if (!title && playerTitle) title = playerTitle;
                    }

                    // Get the thumbnail URL from the image element
                    if (thumbEl) {
                        // `img.src` resolves against the document base URL, so an empty or
                        // missing attribute reports the YouTube Music page URL instead of ''.
                        // Gate on the literal attribute before trusting the resolved value.
                        const rawThumbSrc = (thumbEl.getAttribute('src') || '').trim();
                        thumbnailUrl = rawThumbSrc ? (thumbEl.src || rawThumbSrc) : '';
                    }

                    // Extract like status from the player bar. The bar re-renders after the
                    // player switches videos, so its like state is only trusted once it shows
                    // the title the player reports; until then the status is unknown ('').
                    let likeStatus = '';
                    if (barTitle && barTitle === playerTitle) {
                        const likeRenderer = __spectoPlayerBarElement('likeRenderer', playerBar);
                        const likeButton = __spectoPlayerBarElement('likeButton', playerBar);
                        const dislikeButton = __spectoPlayerBarElement('dislikeButton', playerBar);
                        if (likeRenderer) {
                            const status = likeRenderer.getAttribute('like-status');
                            likeStatus = status === 'LIKE' || status === 'DISLIKE' ? status : 'INDIFFERENT';
                        } else if (likeButton || dislikeButton) {
                            // Redesigned player: like/dislike are toggle buttons that
                            // report their state through `aria-pressed`.
                            if (likeButton && likeButton.getAttribute('aria-pressed') === 'true') {
                                likeStatus = 'LIKE';
                            } else if (dislikeButton && dislikeButton.getAttribute('aria-pressed') === 'true') {
                                likeStatus = 'DISLIKE';
                            } else {
                                likeStatus = 'INDIFFERENT';
                            }
                        }
                    }

                    // Check if track changed
                    const metadataChanged = title !== '' && (title !== lastTitle || artist !== lastArtist);
                    const videoIdChanged = videoId !== '' && videoId !== lastVideoId;
                    // Keep content metadata pending while ad media remains exposed.
                    const trackChanged = !isAd && (metadataChanged || videoIdChanged);
                    if (trackChanged) {
                        if (title !== '') {
                            lastTitle = title;
                            lastArtist = artist;
                        }
                        if (videoId !== '') {
                            lastVideoId = videoId;
                        }
                    }

                    // Detect if actual video content is available
                    // This is a quick DOM check for initial detection.
                    // The API-based musicVideoType detection in fetchSongMetadata
                    // will provide the authoritative value once metadata is loaded.
                    let hasVideo = false;

                    // Quick check: Look for Song/Video toggle buttons
                    const toggleButtons = document.querySelectorAll('tp-yt-paper-button, button, [role="button"]');
                    for (const btn of toggleButtons) {
                        const text = (btn.textContent || btn.innerText || '').trim().toLowerCase();
                        if (text === 'video' || text === 'song') {
                            hasVideo = true;
                            break;
                        }
                    }

                    bridge.postMessage({
                        type: 'STATE_UPDATE',
                        documentGeneration: window.__spectoDocumentGeneration,
                        nativePlaybackGeneration: window.__spectoNativePlaybackGeneration || 0,
                        eventIssuedAtMilliseconds: now,
                        isPlaying: isPlaying,
                        progress: playbackClock.progress,
                        duration: playbackClock.duration,
                        isAd: isAd,
                        hasReadyMedia: hasReadyMedia,
                        title: title,
                        artist: artist,
                        videoId: videoId,
                        mediaVideoId: mediaVideoId,
                        mediaGeneration: mediaGeneration,
                        observerEpoch: observerEpoch,
                        documentID: documentID,
                        thumbnailUrl: thumbnailUrl,
                        trackChanged: trackChanged,
                        likeStatus: likeStatus,
                        hasVideo: hasVideo
                    });
                } catch (e) {}
            }

            // Playback state comes from the <video> element, so its listeners never
            // wait for the player bar; the bar observer only adds paused-state updates.
            function start() {
                setupVideoListeners();
                waitForPlayerBar();
            }

            // Report initial state even before YouTube creates its player bar
            // or media element.
            sendAirPlayStatus();
            if (document.readyState === 'loading') {
                document.addEventListener('DOMContentLoaded', start);
            } else {
                start();
            }
        })();
        """
    }
}
