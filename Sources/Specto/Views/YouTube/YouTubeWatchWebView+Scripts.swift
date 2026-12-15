// swiftlint:disable file_length

import Foundation

// MARK: - Observer & Extraction Scripts

extension YouTubeWatchWebView {
    func markCurrentPlaybackOccurrenceEnded() {
        guard let webView = self.webView else { return }
        let generation = self.documentGeneration.currentGeneration
        guard self.documentGeneration.accepts(generation: generation) else { return }
        webView.evaluateJavaScript(
            """
            if (window.__spectoDocumentGeneration === \(generation)) {
                const video = document.querySelector('video');
                if (video) { video.__spectoEndedReported = true; }
            }
            """,
            completionHandler: nil
        )
    }

    /// Observer script for youtube.com watch pages.
    ///
    /// Posts event-driven `STATE_UPDATE` and `VIDEO_ENDED` messages to the
    /// `youtubePlayer` bridge. Progress updates are driven by media events, with
    /// forced final updates on pause/seek/end, so paused pages do not keep a 1 Hz
    /// bridge loop alive. Also enforces the Specto-managed volume target the same
    /// way the music observer does.
    static var observerScript: String {
        """
        (function() {
            'use strict';

            const bridge = window.webkit.messageHandlers.youtubePlayer;
            const UPDATE_THROTTLE_MS = 1000;
            const MAX_ATTACH_RETRIES = 20;
            var mediaGeneration = 0;
            var mediaVideoId = '';
            var mediaSource = '';
            var lastMediaCurrentTime = 0;
            var mediaIdentityNeedsRefresh = false;
            var lastUpdateTime = 0;
            var trailingUpdateTimeoutId = null;
            var attachRetryCount = 0;
            var attachRetryTimeoutId = null;
            var attachDebounceTimeoutId = null;
            var videoObserver = null;
            \(PlaybackAdDetectionScript.detection)
            \(PlaybackAdDetectionScript.observation)
            const refreshAdObserver = observeAdStateChanges(function() { sendUpdate(true); });

            // When a state update was sent, for ordering it against Specto's
            // commands.
            function epochMilliseconds() {
                return (typeof performance !== 'undefined'
                    && Number.isFinite(performance.timeOrigin)
                    && typeof performance.now === 'function')
                    ? performance.timeOrigin + performance.now()
                    : Date.now();
            }

            // A play the user starts in the page (a click on the video, a key
            // the player handles) is theirs, like Specto's play button: it
            // follows real input by moments. Only trusted input counts, so
            // Specto's own scripts and YouTube's autoplay can't pass for it.
            // The play carries the input's time, so Specto can tell whether
            // the input came after its own last pause. Wall time, like
            // Specto's: WebKit's `performance.now()` stops while the Mac
            // sleeps, and after a sleep a click looked older than the pause.
            const USER_PLAY_INPUT_WINDOW_MS = 1000;
            if (!window.__spectoTracksUserInput && typeof window.addEventListener === 'function') {
                window.__spectoTracksUserInput = true;
                window.__spectoLastUserInputAt = -Infinity;
                ['pointerdown', 'pointerup', 'click', 'keydown'].forEach(function(type) {
                    window.addEventListener(type, function(event) {
                        if (event.isTrusted) { window.__spectoLastUserInputAt = Date.now(); }
                    }, true);
                });
            }

            function moviePlayer() {
                return document.getElementById('movie_player');
            }

            // The caption track on screen: its code, '' while captions are
            // off, or null before the captions module can say.
            function currentCaptionTrackCode() {
                try {
                    const player = moviePlayer();
                    if (!player || typeof player.getOption !== 'function') { return null; }
                    const track = player.getOption('captions', 'track');
                    if (track === undefined || track === null) { return null; }
                    return track.vssId || track.languageCode || '';
                } catch (e) { return null; }
            }

            function videoEl() {
                return document.querySelector('#movie_player video') || document.querySelector('video');
            }

            function videoData() {
                const player = moviePlayer();
                if (player && typeof player.getVideoData === 'function') {
                    try { return player.getVideoData(); } catch (e) { return null; }
                }
                return null;
            }

            function currentVideoId() {
                const data = videoData();
                return (data && (data.video_id || data.videoId)) || '';
            }

            function currentTitle() {
                const data = videoData();
                if (data && data.title) { return data.title; }
                return document.title.replace(/ - YouTube$/, '');
            }

            function clearTrailingUpdate() {
                if (trailingUpdateTimeoutId) {
                    clearTimeout(trailingUpdateTimeoutId);
                    trailingUpdateTimeoutId = null;
                }
            }

            function sendUpdate(force) {
                try {
                    const video = videoEl();
                    if (!video) { return; }
                    bindVideoIdentity(video, false);
                    applyPendingSeek(video);

                    if (force) {
                        clearTrailingUpdate();
                    } else {
                        const now = Date.now();
                        const elapsed = now - lastUpdateTime;
                        if (elapsed < UPDATE_THROTTLE_MS) {
                            if (!trailingUpdateTimeoutId && !video.paused && !video.ended) {
                                trailingUpdateTimeoutId = setTimeout(function() {
                                    trailingUpdateTimeoutId = null;
                                    sendUpdate(true);
                                }, UPDATE_THROTTLE_MS - elapsed);
                            }
                            return;
                        }
                    }
                    lastUpdateTime = Date.now();

                    const videoId = currentVideoId();
                    const hasReadyMedia = !!(video.currentSrc && video.readyState >= 1);
                    const hasMediaError = !!video.error;
                    const data = videoData();
                    const isLive = !!(
                        (data && data.isLive === true)
                        || (hasReadyMedia && !isFinite(video.duration))
                    );
                    // A live stream the streamer lets viewers rewind (DVR):
                    // report the position and length within its seekable
                    // window, so the bar can scrub it like a video. The
                    // player response says so; without it, a window longer
                    // than two minutes is taken as DVR.
                    let liveWindowStart = null;
                    let liveWindowEnd = null;
                    if (isLive && video.seekable && video.seekable.length > 0) {
                        const start = video.seekable.start(0);
                        const end = video.seekable.end(video.seekable.length - 1);
                        let dvrFlag;
                        try {
                            const player = moviePlayer();
                            const response = player && typeof player.getPlayerResponse === 'function'
                                ? player.getPlayerResponse() : null;
                            dvrFlag = response && response.videoDetails
                                ? response.videoDetails.isLiveDvrEnabled : undefined;
                        } catch (e) {}
                        const isDvr = dvrFlag === true || (dvrFlag !== false && end - start > 120);
                        if (isDvr && isFinite(start) && isFinite(end) && end > start) {
                            liveWindowStart = start;
                            liveWindowEnd = end;
                        }
                    }
                    // That range is not always the stream's: measured on an iPad
                    // and on the Mac (2026-12-14), its end stood about an hour past
                    // what played and never moved, so the bar never filled, Live
                    // stayed dim, and a seek to the end stopped the player. So the
                    // window, and whether playback is at the live head, come from
                    // YouTube's own player, in the element's time so that every seek
                    // stays a write to `currentTime`; the element's range above is
                    // the fallback where the player doesn't answer. At the live head
                    // the window ends where playback is, which is what fills the bar
                    // and lights Live.
                    let liveWindowFromPlayer = false;
                    // Not during an ad: the player then describes the ad.
                    if (isLive && !isAdShowing()) {
                        try {
                            const player = moviePlayer();
                            const state = player && typeof player.getProgressState === 'function'
                                ? player.getProgressState() : null;
                            const now = video.currentTime || 0;
                            // In the middle of a jump to the live head the player has no
                            // numbers for a moment: the window it gave last stays.
                            if (state && !isFinite(state.current)
                                && typeof window.__spectoLiveWindowEnd === 'number'
                                && typeof window.__spectoLiveWindowStart === 'number') {
                                liveWindowFromPlayer = true;
                                liveWindowStart = window.__spectoLiveWindowStart;
                                liveWindowEnd = Math.max(window.__spectoLiveWindowEnd, now);
                            } else if (state && isFinite(state.current) && isFinite(state.seekableStart)
                                && isFinite(state.seekableEnd) && state.seekableEnd > state.seekableStart) {
                                const response = typeof player.getPlayerResponse === 'function'
                                    ? player.getPlayerResponse() : null;
                                const dvrFlag = response && response.videoDetails
                                    ? response.videoDetails.isLiveDvrEnabled : undefined;
                                const length = state.seekableEnd - state.seekableStart;
                                const isDvr = dvrFlag === true || (dvrFlag !== false && length > 120);
                                const atHead = state.isAtLiveHead === true
                                    || (typeof player.isAtLiveHead === 'function' && player.isAtLiveHead() === true);
                                const shift = now - state.current;
                                liveWindowFromPlayer = true;
                                if (isDvr) {
                                    liveWindowStart = state.seekableStart + shift;
                                    liveWindowEnd = atHead
                                        ? Math.max(now, liveWindowStart + 1)
                                        : Math.max(state.seekableEnd + shift, now);
                                } else {
                                    liveWindowStart = null;
                                    liveWindowEnd = null;
                                }
                            }
                        } catch (e) {}
                    }
                    window.__spectoLiveWindowEnd = liveWindowFromPlayer ? liveWindowEnd : null;
                    const isLiveDvr = liveWindowStart !== null;
                    window.__spectoLiveWindowStart = liveWindowStart;
                    const pendingSeekApplied = window.__spectoPendingSeekApplied === true;
                    const pendingSeekFailed = window.__spectoPendingSeekFailed === true;
                    const pendingSeekTarget = window.__spectoPendingSeekResultTarget;
                    const pendingSeekVideoId = window.__spectoPendingSeekResultVideoId || '';
                    const pendingSeekAttempt = window.__spectoPendingSeekAttempt;
                    const nativePausePending = window.__spectoNativePausePending === true;
                    bridge.postMessage({
                        type: 'STATE_UPDATE',
                        documentGeneration: window.__spectoDocumentGeneration,
                        mediaGeneration: video.__spectoMediaGeneration || mediaGeneration,
                        isPlaying: !video.paused && !video.ended,
                        progress: isLiveDvr
                            ? Math.max(0, (video.currentTime || 0) - liveWindowStart)
                            : (video.currentTime || 0),
                        duration: isLiveDvr
                            ? liveWindowEnd - liveWindowStart
                            : ((video.duration && isFinite(video.duration)) ? video.duration : 0),
                        hasReadyMedia: hasReadyMedia,
                        hasMediaError: hasMediaError,
                        videoId: videoId,
                        boundVideoId: video.__spectoBoundVideoId || '',
                        title: currentTitle(),
                        isAd: isAdShowing(),
                        isLive: isLive,
                        isLiveDvr: isLiveDvr,
                        pendingSeekApplied: pendingSeekApplied,
                        pendingSeekFailed: pendingSeekFailed,
                        pendingSeekTarget: pendingSeekTarget,
                        pendingSeekVideoId: pendingSeekVideoId,
                        pendingSeekAttempt: pendingSeekAttempt,
                        nativePausePending: nativePausePending,
                        captionTrack: currentCaptionTrackCode(),
                        userPlayInputAtMilliseconds: (!video.paused
                            && typeof window.__spectoUserPlayInputAt === 'number')
                            ? window.__spectoUserPlayInputAt : null,
                        eventIssuedAtMilliseconds: epochMilliseconds()
                    });
                    if (pendingSeekApplied) window.__spectoPendingSeekApplied = false;
                    if (pendingSeekFailed) window.__spectoPendingSeekFailed = false;
                    if (pendingSeekApplied || pendingSeekFailed) {
                        window.__spectoPendingSeekResultTarget = null;
                        window.__spectoPendingSeekResultVideoId = null;
                    }
                } catch (e) {
                    console.log('[SpectoYT] update error: ' + e);
                }
            }

            function bindVideoIdentity(video, transitionEvidence) {
                if (!video || video !== videoEl()) { return; }
                const videoId = currentVideoId();
                const resolvedVideoId = videoId
                    || (!video.__spectoBoundVideoId
                        ? (window.__spectoPendingSeekVideoId || '')
                        : '');
                const source = video.currentSrc || video.src || '';
                const currentTime = Number.isFinite(video.currentTime) ? video.currentTime : 0;
                const hasBoundOccurrence = !!video.__spectoMediaGeneration;
                const isReplacementElement = !hasBoundOccurrence && mediaGeneration > 0;
                const previousMediaVideoId = mediaVideoId;
                const sourceChanged = hasBoundOccurrence && source !== mediaSource;
                const activePendingSeekRecovery = window.__spectoPendingSeekAttempt != null
                    && (
                        (window.__spectoPendingSeekInFlightAttempt != null
                            && window.__spectoPendingSeekInFlightAttempt === window.__spectoPendingSeekAttempt)
                        || (window.__spectoPendingSeekMonitoringAttempt != null
                            && window.__spectoPendingSeekMonitoringAttempt === window.__spectoPendingSeekAttempt)
                    )
                    && !sourceChanged
                    && (!resolvedVideoId || !mediaVideoId || resolvedVideoId === mediaVideoId);
                const mediaTimeReset = hasBoundOccurrence
                    && !activePendingSeekRecovery
                    && currentTime + 2 < lastMediaCurrentTime;
                const identityChanged = !!resolvedVideoId
                    && !!mediaVideoId
                    && resolvedVideoId !== mediaVideoId;
                const identityBecameKnown = !!resolvedVideoId && !mediaVideoId;
                const shouldBind = !hasBoundOccurrence
                    || sourceChanged
                    || mediaTimeReset
                    || (identityChanged && transitionEvidence === true);

                if (!shouldBind) {
                    if (identityBecameKnown || (identityChanged && mediaIdentityNeedsRefresh)) {
                        mediaVideoId = resolvedVideoId;
                        video.__spectoBoundVideoId = resolvedVideoId;
                        mediaIdentityNeedsRefresh = false;
                    }
                    if (!identityChanged) lastMediaCurrentTime = currentTime;
                    return;
                }

                mediaGeneration += 1;
                mediaVideoId = resolvedVideoId;
                mediaSource = source;
                lastMediaCurrentTime = currentTime;
                mediaIdentityNeedsRefresh = (isReplacementElement || sourceChanged || mediaTimeReset)
                    && (!resolvedVideoId || resolvedVideoId === previousMediaVideoId);
                video.__spectoMediaGeneration = mediaGeneration;
                video.__spectoEndedReported = false;
                video.__spectoBoundVideoId = resolvedVideoId;
                window.__spectoPendingSeekInFlightAttempt = null;
            }

            function armEndedOccurrence(video) {
                if (!video || video !== videoEl() || video.ended) { return; }
                bindVideoIdentity(video, false);
                if (video.__spectoEndedReported === true) {
                    mediaGeneration += 1;
                    video.__spectoMediaGeneration = mediaGeneration;
                }
                video.__spectoEndedReported = false;
            }

            function sendEnded(video) {
                if (video !== videoEl() || !video.ended || video.__spectoEndedReported === true) {
                    return;
                }
                video.__spectoEndedReported = true;
                bridge.postMessage({
                    type: 'VIDEO_ENDED',
                    documentGeneration: window.__spectoDocumentGeneration,
                    mediaGeneration: video.__spectoMediaGeneration || mediaGeneration,
                    pendingSeekAttempt: window.__spectoPendingSeekAttempt,
                    eventIssuedAtMilliseconds: Date.now(),
                    videoId: video.__spectoBoundVideoId || currentVideoId(),
                    isAd: isAdShowing()
                });
            }

            function enforceVolume(video) {
                if (typeof window.__spectoApplyTargetVolume === 'function') {
                    window.__spectoApplyTargetVolume(video);
                    return;
                }
                const target = window.__spectoTargetVolume;
                // YouTube persists its own mute state across sessions; Specto
                // owns audio, so unmute whenever our target volume is audible.
                if (typeof target === 'number' && target > 0 && video.muted) {
                    video.muted = false;
                    const player = moviePlayer();
                    if (player && typeof player.unMute === 'function') {
                        try { player.unMute(); } catch (e) {}
                    }
                }
                if (typeof target === 'number' && target <= 0 && !video.muted) {
                    video.muted = true;
                    const player = moviePlayer();
                    if (player && typeof player.mute === 'function') {
                        try { player.mute(); } catch (e) {}
                    }
                }
                if (typeof target === 'number' && Math.abs(video.volume - target) > 0.01) {
                    video.volume = target;
                }
            }

            // Apply a pending resume-seek from a session-identity-switch reload.
            // The <video> is created by the player JS after navigation and may
            // not be seekable immediately, so this is called from attach() and
            // media readiness/progress events until metadata is ready. Scoped to
            // this document: window.__spectoPendingSeek is re-injected per page
            // load, so it cannot leak into a later video.
            function applyPendingSeek(video) {
                const target = window.__spectoPendingSeek;
                if (typeof target !== 'number') { return; }
                // An ad can expose the creative's video ID; never consume the
                // requested content seek against advertisement media.
                if (isAdShowing()) { return; }
                if (video.readyState < 1 || !video.currentSrc) { return; }
                const expectedVideoId = window.__spectoPendingSeekVideoId;
                const boundVideoId = video.__spectoBoundVideoId || '';
                if (expectedVideoId && boundVideoId !== expectedVideoId) {
                    // Metadata can lead the physical media during SPA changes.
                    // Keep the target armed until this element is actually bound
                    // to the requested content occurrence.
                    return;
                }
                if (!video.seekable || video.seekable.length === 0) { return; }
                const seekAttempt = window.__spectoPendingSeekAttempt || 0;
                window.__spectoPendingSeekAttempt = seekAttempt;
                if (window.__spectoPendingSeekInFlightAttempt === seekAttempt) { return; }
                window.__spectoPendingSeekInFlightAttempt = seekAttempt;
                window.__spectoPendingSeekMonitoringAttempt = seekAttempt;
                try {
                    const seekMediaGeneration = video.__spectoMediaGeneration || 0;
                    const seekSource = video.currentSrc;
                    function stillOwnsSeekOperation() {
                        return video === videoEl()
                            && window.__spectoPendingSeek === target
                            && (window.__spectoPendingSeekVideoId || '') === (expectedVideoId || '')
                            && (video.__spectoBoundVideoId || '') === (expectedVideoId || '')
                            && (video.__spectoMediaGeneration || 0) === seekMediaGeneration
                            && video.currentSrc === seekSource
                            && window.__spectoPendingSeekAttempt === seekAttempt
                            && window.__spectoPendingSeekInFlightAttempt === seekAttempt;
                    }
                    const firstSeekable = \(firstSeekableScript);
                    const lastSeekable = \(lastSeekableScript);
                    const hasFiniteDuration = video.duration && isFinite(video.duration);
                    // A rewindable live stream's positions count from its
                    // seekable window's start (see sendUpdate), whether or
                    // not the element reports a finite duration.
                    const isLiveWindow = typeof window.__spectoLiveWindowStart === 'number';
                    const resolvedTarget = isLiveWindow
                        ? Math.min(Math.max(firstSeekable + target, firstSeekable), lastSeekable)
                        : hasFiniteDuration
                            ? Math.min(Math.max(target, 0), video.duration)
                            : Math.min(Math.max(target, firstSeekable), lastSeekable);
                    window.__spectoPendingSeekWaits = 0;
                    window.__spectoPendingSeekRetried = false;
                    window.__spectoPendingSeekResolvedTarget = resolvedTarget;
                    window.__spectoPendingSeekMediaGeneration = seekMediaGeneration;
                    window.__spectoPendingSeekSource = seekSource;
                    window.__spectoPendingSeekExpectedVideoId = expectedVideoId;
                    let recoverySettled = false;
                    let recoveryConfirmed = false;
                    let deadlineTimer = null;
                    function clearPendingSeekConfirmation() {
                        if (deadlineTimer !== null && typeof clearTimeout === 'function') {
                            clearTimeout(deadlineTimer);
                        }
                        deadlineTimer = null;
                        if (window.__spectoPendingSeekConfirmHandler === handleSeekObservation) {
                            window.__spectoPendingSeekConfirmHandler = null;
                            if (window.__spectoPendingSeekMonitoringAttempt === seekAttempt) {
                                window.__spectoPendingSeekMonitoringAttempt = null;
                            }
                        }
                    }
                    function stillMatchesRecoveryMedia() {
                        return video === videoEl()
                            && (video.__spectoBoundVideoId || '') === (expectedVideoId || '')
                            && (video.__spectoMediaGeneration || 0) === seekMediaGeneration
                            && video.currentSrc === seekSource
                            && window.__spectoPendingSeekAttempt === seekAttempt;
                    }
                    function reportSeekResult() {
                        if (recoverySettled) return;
                        recoverySettled = true;
                        clearPendingSeekConfirmation();
                        if (!stillOwnsSeekOperation()) return;
                        if (!video.seeking && Math.abs(video.currentTime - resolvedTarget) <= 1.5) {
                            window.__spectoPendingSeek = null;
                            window.__spectoPendingSeekVideoId = null;
                            window.__spectoPendingSeekWaits = 0;
                            window.__spectoPendingSeekApplied = true;
                            window.__spectoPendingSeekResultTarget = target;
                            window.__spectoPendingSeekResultVideoId = expectedVideoId
                                || currentVideoId()
                                || video.__spectoBoundVideoId
                                || '';
                        } else {
                            window.__spectoPendingSeek = null;
                            window.__spectoPendingSeekVideoId = null;
                            window.__spectoPendingSeekWaits = 0;
                            window.__spectoPendingSeekFailed = true;
                            window.__spectoPendingSeekResultTarget = target;
                            window.__spectoPendingSeekResultVideoId = expectedVideoId
                                || currentVideoId()
                                || video.__spectoBoundVideoId
                                || '';
                        }
                        window.__spectoPendingSeekInFlightAttempt = null;
                        sendUpdate(true);
                    }
                    // Re-assert once if the player clobbers currentTime back near 0,
                    // then wait again before reporting success.
                    function handleSeekObservation(observedVideo) {
                        if (recoverySettled) return;
                        if (observedVideo && observedVideo !== video) return;
                        if (recoveryConfirmed) {
                            if (!stillMatchesRecoveryMedia()) {
                                recoverySettled = true;
                                clearPendingSeekConfirmation();
                                return;
                            }
                            if (!video.seeking
                                && video.currentTime < resolvedTarget - 1.5
                                && !window.__spectoPendingSeekRetried) {
                                window.__spectoPendingSeekRetried = true;
                                try { video.currentTime = resolvedTarget; } catch (e) {}
                                recoverySettled = true;
                                clearPendingSeekConfirmation();
                            }
                            return;
                        }
                        if (!stillOwnsSeekOperation()) {
                            recoverySettled = true;
                            clearPendingSeekConfirmation();
                            return;
                        }
                        if (video.seeking) return;
                        if (Math.abs(video.currentTime - resolvedTarget) <= 1.5) {
                            recoveryConfirmed = true;
                            window.__spectoPendingSeek = null;
                            window.__spectoPendingSeekVideoId = null;
                            window.__spectoPendingSeekWaits = 0;
                            window.__spectoPendingSeekApplied = true;
                            window.__spectoPendingSeekResultTarget = target;
                            window.__spectoPendingSeekResultVideoId = expectedVideoId
                                || currentVideoId()
                                || video.__spectoBoundVideoId
                                || '';
                            window.__spectoPendingSeekInFlightAttempt = null;
                            sendUpdate(true);
                            return;
                        }
                        if (!window.__spectoPendingSeekRetried) {
                            window.__spectoPendingSeekRetried = true;
                            try { video.currentTime = resolvedTarget; } catch (e) {}
                        }
                    }
                    window.__spectoPendingSeekConfirmHandler = handleSeekObservation;
                    video.currentTime = resolvedTarget;
                    deadlineTimer = setTimeout(function() {
                        if (recoverySettled) return;
                        if (recoveryConfirmed) {
                            if (stillMatchesRecoveryMedia()
                                && !video.seeking
                                && video.currentTime < resolvedTarget - 1.5
                                && !window.__spectoPendingSeekRetried) {
                                window.__spectoPendingSeekRetried = true;
                                try { video.currentTime = resolvedTarget; } catch (e) {}
                            }
                            recoverySettled = true;
                            clearPendingSeekConfirmation();
                            return;
                        }
                        if (!stillOwnsSeekOperation()) {
                            recoverySettled = true;
                            clearPendingSeekConfirmation();
                            return;
                        }
                        if (Math.abs(video.currentTime - resolvedTarget) > 1.5 && !window.__spectoPendingSeekRetried) {
                            window.__spectoPendingSeekRetried = true;
                            try { video.currentTime = resolvedTarget; } catch (e) {}
                            deadlineTimer = setTimeout(reportSeekResult, 400);
                            return;
                        }
                        reportSeekResult();
                    }, 1500);
                } catch (e) {
                    if (window.__spectoPendingSeekInFlightAttempt === seekAttempt) {
                        window.__spectoPendingSeekInFlightAttempt = null;
                    }
                    if (window.__spectoPendingSeekMonitoringAttempt === seekAttempt) {
                        window.__spectoPendingSeekMonitoringAttempt = null;
                    }
                }
            }

            function disableAutonav() {
                try {
                    const toggle = document.querySelector('.ytp-autonav-toggle-button');
                    if (toggle && toggle.getAttribute('aria-checked') === 'true') {
                        toggle.click();
                        console.log('[SpectoYT] Disabled YouTube autonav');
                    }
                } catch (e) {}
            }

            function eventVideo(event) {
                return (event && event.currentTarget) || videoEl();
            }

            function handlePlaybackStarted(event) {
                const video = eventVideo(event);
                if (!video) return;
                if (event && event.type === 'play') {
                    const inputAt = window.__spectoLastUserInputAt;
                    const inputAge = Date.now() - inputAt;
                    // Input from before the clock was set back doesn't count,
                    // now or once the clock catches up with it.
                    if (inputAge < 0) { window.__spectoLastUserInputAt = -Infinity; }
                    window.__spectoUserPlayInputAt =
                        inputAge >= 0 && inputAge <= USER_PLAY_INPUT_WINDOW_MS ? inputAt : null;
                }
                bindVideoIdentity(video, false);
                armEndedOccurrence(video);
                enforceVolume(video);
                sendUpdate(true);
            }

            function handlePlaybackStopped(event) {
                const video = eventVideo(event);
                if (!video) return;
                if (event && event.type === 'pause') {
                    window.__spectoNativePausePending = false;
                    window.__spectoUserPlayInputAt = null;
                }
                if (event && (event.type === 'loadedmetadata' || event.type === 'canplay')) {
                    bindVideoIdentity(video, true);
                } else {
                    bindVideoIdentity(video, false);
                }
                if (event && (event.type === 'seeked' || event.type === 'loadedmetadata'
                    || event.type === 'canplay')) {
                    armEndedOccurrence(video);
                    if (typeof window.__spectoPendingSeekConfirmHandler === 'function') {
                        window.__spectoPendingSeekConfirmHandler(video);
                    }
                }
                sendUpdate(true);
            }

            function handleTimelineUpdate(event) {
                const video = eventVideo(event);
                if (!video) return;
                bindVideoIdentity(video, false);
                if (typeof window.__spectoPendingSeekConfirmHandler === 'function') {
                    window.__spectoPendingSeekConfirmHandler(video);
                }
                applyPendingSeek(video);
                if (!video.paused && !video.ended) {
                    sendUpdate(false);
                }
            }

            function handleEnded(event) {
                const endedVideo = event.currentTarget;
                sendUpdate(true);
                sendEnded(endedVideo);
            }

            function attach() {
                refreshAdObserver();
                disableAutonav();
                const video = videoEl();
                if (!video) { return false; }
                const videoId = currentVideoId();
                if (video.__spectoAttached) {
                    applyPendingSeek(video);
                    if (videoId && video.__spectoAttachedVideoId !== videoId) {
                        video.__spectoAttachedVideoId = videoId;
                        bindVideoIdentity(video, true);
                        armEndedOccurrence(video);
                        sendUpdate(true);
                    }
                    return true;
                }
                video.__spectoAttached = true;
                video.__spectoAttachedVideoId = videoId || '';
                video.__spectoEndedReported = false;
                bindVideoIdentity(video, video.readyState >= 1);
                armEndedOccurrence(video);
                attachRetryCount = 0;

                ['play', 'playing'].forEach(function(evt) {
                    video.addEventListener(evt, handlePlaybackStarted);
                });
                ['pause', 'seeked', 'loadedmetadata', 'durationchange', 'canplay', 'waiting', 'error'].forEach(function(evt) {
                    video.addEventListener(evt, handlePlaybackStopped);
                });
                video.addEventListener('timeupdate', handleTimelineUpdate);
                video.addEventListener('ended', handleEnded);
                video.addEventListener('volumechange', function() {
                    enforceVolume(video);
                });

                enforceVolume(video);
                applyPendingSeek(video);
                sendUpdate(true);
                return true;
            }

            function scheduleAttach() {
                if (attachDebounceTimeoutId) { return; }
                attachDebounceTimeoutId = setTimeout(function() {
                    attachDebounceTimeoutId = null;
                    attach();
                }, 100);
            }

            function installVideoObserver() {
                if (videoObserver || typeof MutationObserver !== 'function') { return false; }
                const root = document.documentElement || document.body;
                if (!root) { return false; }
                videoObserver = new MutationObserver(scheduleAttach);
                videoObserver.observe(root, { childList: true, subtree: true });
                return true;
            }

            function attachWithBoundedRetry() {
                if (attach()) { return; }
                if (!installVideoObserver() && attachRetryCount < MAX_ATTACH_RETRIES && !attachRetryTimeoutId) {
                    attachRetryCount += 1;
                    attachRetryTimeoutId = setTimeout(function() {
                        attachRetryTimeoutId = null;
                        attachWithBoundedRetry();
                    }, 500);
                }
            }

            installVideoObserver();
            if (document.readyState === 'loading') {
                document.addEventListener('DOMContentLoaded', attachWithBoundedRetry);
            } else {
                attachWithBoundedRetry();
            }
        })();
        """
    }

    /// Stops the chrome-hiding extraction and drops its style elements.
    ///
    /// Consent, CAPTCHA and sign-in interstitials are deliberately allowed to
    /// commit in this WebView so the user can clear them, but the
    /// document-start blackout hides every element — and a `visibility:
    /// hidden` element cannot be hit-tested, so the form is both invisible and
    /// unclickable. Revealing the page is the only way out of that dead end.
    static var revealInterstitialScript: String {
        """
        (function() {
            try {
                if (typeof window.__spectoStopYTExtraction === 'function') {
                    window.__spectoStopYTExtraction();
                }
            } catch (e) {}
            ['specto-yt-blackout', 'specto-yt-video-style'].forEach(function(id) {
                const style = document.getElementById(id);
                if (style && style.parentNode) { style.parentNode.removeChild(style); }
            });
        })();
        """
    }

    static var fullscreenRedirectScript: String {
        """
        (function() {
            'use strict';
            const bridge = window.webkit.messageHandlers.youtubePlayer;
            function redirect() {
                const activation = window.navigator && window.navigator.userActivation;
                if (activation && !activation.isActive) {
                    return Promise.reject(new TypeError('Full screen requires a user gesture'));
                }
                bridge.postMessage({
                    type: 'TOGGLE_FULLSCREEN',
                    documentGeneration: window.__spectoDocumentGeneration
                });
                return Promise.resolve();
            }
            ['requestFullscreen', 'webkitRequestFullscreen', 'webkitRequestFullScreen'].forEach(function(name) {
                if (typeof Element.prototype[name] === 'function') {
                    Element.prototype[name] = redirect;
                }
            });
        })();
        """
    }

    /// Sections of the watch page Specto never shows: the masthead and guide,
    /// the description, comments, related videos, live chat and engagement
    /// panels. Specto draws its own from the API. The blackout only makes
    /// them invisible, so without this YouTube still lays them out, loads
    /// the first page of comments and fetches their avatars and fonts.
    static let unusedWatchSectionSelectors = [
        "ytd-masthead", "#masthead-container", "tp-yt-app-drawer", "#guide",
        "ytd-mini-guide-renderer", "#below", "ytd-watch-metadata", "ytd-comments",
        "#secondary", "#related", "#chat-container", "#chat", "ytd-live-chat-frame",
        "#panels", "ytd-engagement-panel-section-list-renderer", "ytd-merch-shelf-renderer",
    ]

    /// Document-start blackout: the page is black from its very first paint
    /// so YouTube's layout never flashes before extraction runs. Uses
    /// element selectors only, so the extraction script's class-based
    /// `.specto-visible` chain (and caption whitelists) win once applied.
    ///
    /// It also takes `unusedWatchSectionSelectors` out of layout with
    /// `display: none`. `:not(.specto-visible)` keeps that off the video's
    /// ancestor chain, should YouTube ever move the player into one of them.
    /// `revealInterstitialScript` removes this style, so an interstitial gets
    /// the whole page back.
    static var blackoutScript: String {
        """
        (function() {
            'use strict';
            const style = document.createElement('style');
            style.id = 'specto-yt-blackout';
            style.textContent = `
                html, body { background: #000 !important; }
                html *, body * { visibility: hidden !important; }
                :is(\(self.unusedWatchSectionSelectors.joined(separator: ", "))):not(.specto-visible) {
                    display: none !important;
                }
            `;
            document.documentElement.appendChild(style);
        })();
        """
    }

    /// Extraction script: hides all youtube.com chrome and leaves only the
    /// video surface visible, so the WebView can dock into native views.
    ///
    /// Same ancestor-chain visibility approach as the music video mode
    /// (`SingletonPlayerWebView+VideoMode`), targeting the watch-page DOM.
    /// Defines `window.__spectoExtractVideo()` and runs it; `didFinish` calls
    /// it again for cached/fast loads. Enforcement uses bounded RAF bursts plus
    /// a DOM observer so steady state does not keep a per-frame loop alive.
    static var extractionScript: String {
        """
        (function() {
            'use strict';

            const styleId = 'specto-yt-video-style';
            const MAX_ENFORCEMENT_FRAMES = 12;
            const MUTATION_ENFORCEMENT_FRAMES = 6;

            function ensureStyle() {
                let style = document.getElementById(styleId);
                if (!style) {
                    style = document.createElement('style');
                    style.id = styleId;
                    document.head.appendChild(style);
                }

                style.textContent = `
                    /* Hide everything by default */
                    html, body, * {
                        visibility: hidden !important;
                    }

                    /* Show precisely the video's ancestor chain */
                    .specto-visible {
                        visibility: visible !important;
                        opacity: 1 !important;
                        padding: 0 !important;
                        margin: 0 !important;
                        background: #000 !important;
                    }

                    .specto-visible {
                        width: 100vw !important;
                        height: 100vh !important;
                        position: fixed !important;
                        top: 0 !important;
                        left: 0 !important;
                        overflow: visible !important;
                    }

                    video.specto-visible {
                        z-index: 2147483647 !important;
                        object-fit: contain !important;
                    }

                    /* Captions are overlay siblings of the video, not
                       ancestors — keep them visible above it. */
                    .ytp-caption-window-container,
                    .ytp-caption-window-container *,
                    .caption-window, .caption-window * {
                        visibility: visible !important;
                        z-index: 2147483647 !important;
                    }

                    /* YouTube raises captions when its (invisible) controls
                       show on hover — pin them to the bottom instead. The
                       iPhone's Shorts feed raises them above its own caption
                       (--specto-caption-bottom). */
                    .caption-window.ytp-caption-window-bottom {
                        bottom: var(--specto-caption-bottom, 4%) !important;
                        top: auto !important;
                        margin-bottom: 0 !important;
                    }

                    /* Keep YouTube's own controls/overlays hidden */
                    .ytp-chrome-bottom, .ytp-chrome-top, .ytp-gradient-bottom,
                    .ytp-gradient-top, .ytp-ce-element, .ytp-cards-teaser,
                    .ytp-pause-overlay, .ytp-endscreen-content {
                        display: none !important;
                    }

                    /* YouTube hides the cursor over an idle player
                       (ytp-autohide sets cursor: none); the native app owns
                       the cursor, so force it back everywhere. */
                    html, body, #movie_player, #movie_player *, video {
                        cursor: auto !important;
                    }

                    html, body {
                        background: #000 !important;
                        overflow: hidden !important;
                        visibility: visible !important;
                    }
                `;
            }

            function extractionState() {
                if (!window.__spectoYTExtraction) {
                    window.__spectoYTExtraction = {
                        active: false,
                        observer: null,
                        markedObserver: null,
                        markedElements: [],
                        rafScheduled: false,
                        rafHandle: null,
                        remainingFrames: 0
                    };
                }
                return window.__spectoYTExtraction;
            }

            function clearMarkers() {
                document.querySelectorAll('.specto-visible').forEach(function(el) {
                    el.classList.remove('specto-visible');
                });
            }

            function stopExtraction() {
                const state = extractionState();
                state.active = false;
                window.__spectoYTVideoActive = false;
                state.remainingFrames = 0;
                if (state.observer) {
                    state.observer.disconnect();
                    state.observer = null;
                }
                if (state.markedObserver) {
                    state.markedObserver.disconnect();
                    state.markedObserver = null;
                }
                state.markedElements = [];
                if (state.rafHandle !== null && typeof cancelAnimationFrame === 'function') {
                    cancelAnimationFrame(state.rafHandle);
                }
                state.rafScheduled = false;
                state.rafHandle = null;
                clearMarkers();
            }

            function markAncestors() {
                const state = extractionState();
                if (!window.__spectoYTVideoActive) { return false; }
                const video = document.querySelector('#movie_player video') || document.querySelector('video');
                if (!video) { return false; }

                const visibleChain = [];
                let current = video;
                while (current && current !== document.documentElement) {
                    visibleChain.push(current);
                    current = current.parentElement;
                }

                document.querySelectorAll('.specto-visible').forEach(function(el) {
                    if (visibleChain.indexOf(el) === -1) {
                        el.classList.remove('specto-visible');
                    }
                });
                visibleChain.forEach(function(el) {
                    el.classList.add('specto-visible');
                });
                state.markedElements = visibleChain;
                reobserveMarkedElements();
                return true;
            }

            function reobserveMarkedElements() {
                const state = extractionState();
                if (!state.markedObserver) { return; }
                state.markedObserver.disconnect();
                state.markedElements.forEach(function(el) {
                    state.markedObserver.observe(el, {
                        attributes: true,
                        attributeFilter: ['class', 'style', 'hidden']
                    });
                });
            }

            function runEnforcementFrame() {
                const state = extractionState();
                state.rafScheduled = false;
                state.rafHandle = null;
                if (!state.active || !window.__spectoYTVideoActive) { return; }
                markAncestors();
                state.remainingFrames -= 1;
                if (state.remainingFrames > 0) {
                    scheduleEnforcement(0);
                }
            }

            function scheduleEnforcement(frameCount) {
                const state = extractionState();
                if (!state.active || !window.__spectoYTVideoActive) { return; }
                state.remainingFrames = Math.max(state.remainingFrames, frameCount);
                if (state.rafScheduled) { return; }
                state.rafScheduled = true;
                state.rafHandle = requestAnimationFrame(runEnforcementFrame);
            }

            function installObserver() {
                const state = extractionState();
                if (state.observer || typeof MutationObserver !== 'function') { return; }
                const root = document.documentElement || document.body;
                if (!root) { return; }
                state.observer = new MutationObserver(function() {
                    if (state.active && window.__spectoYTVideoActive) {
                        scheduleEnforcement(MUTATION_ENFORCEMENT_FRAMES);
                    }
                });
                state.observer.observe(root, { childList: true, subtree: true });
                state.markedObserver = new MutationObserver(function() {
                    if (state.active && window.__spectoYTVideoActive) {
                        scheduleEnforcement(1);
                    }
                });
                reobserveMarkedElements();
            }

            window.__spectoStopYTExtraction = stopExtraction;

            window.__spectoExtractVideo = function() {
                if (window.__spectoYTExtraction && window.__spectoYTExtraction.active) {
                    stopExtraction();
                }
                ensureStyle();
                const state = extractionState();
                state.active = true;
                window.__spectoYTVideoActive = true;
                installObserver();
                scheduleEnforcement(MAX_ENFORCEMENT_FRAMES);
                return { success: true };
            };

            window.__spectoExtractVideo();
        })();
        """
    }
}

// MARK: - Playback Controls

extension YouTubeWatchWebView {
    /// Toggles play/pause on the watch page's video element.
    func playPause() {
        self.webView?.evaluateJavaScript(
            """
            (function() {
                const video = document.querySelector('#movie_player video') || document.querySelector('video');
                if (!video) { return 'no-video'; }
                if (video.paused) {
                    window.__spectoNativePausePending = false;
                    video.play();
                    return 'playing';
                } else {
                    window.__spectoNativePausePending = true;
                    // Input from before Specto's pause can't start the next play.
                    window.__spectoLastUserInputAt = -Infinity;
                    video.pause();
                    return 'paused';
                }
            })();
            """,
            completionHandler: nil
        )
    }

    /// Resumes playback.
    func play() {
        self.webView?.evaluateJavaScript(
            """
            (function() {
                window.__spectoNativePausePending = false;
                const video = document.querySelector('#movie_player video') || document.querySelector('video');
                if (video && video.paused) { video.play(); }
            })();
            """,
            completionHandler: nil
        )
    }

    /// Pauses playback.
    func pause() {
        self.webView?.evaluateJavaScript(
            """
            (function() {
                // Input from before Specto's pause can't start the next play.
                window.__spectoLastUserInputAt = -Infinity;
                const video = document.querySelector('#movie_player video') || document.querySelector('video');
                // A paused video fires no pause event to clear the mark, so
                // no pause is pending.
                window.__spectoNativePausePending = !video || !video.paused;
                if (video && !video.paused) { video.pause(); }
            })();
            """,
            completionHandler: nil
        )
    }

    /// Seeks to a position in seconds. In a rewindable live stream the
    /// position counts from the start of its seekable window, as the observer
    /// reports it.
    func seek(to time: Double) {
        guard time.isFinite, time >= 0 else { return }
        self.webView?.evaluateJavaScript(
            """
            (function() {
                const video = document.querySelector('#movie_player video') || document.querySelector('video');
                if (!video) { return; }
                const offset = typeof window.__spectoLiveWindowStart === 'number' ? window.__spectoLiveWindowStart : 0;
                video.currentTime = offset + \(time);
            })();
            """,
            completionHandler: nil
        )
    }

    /// Evaluates JavaScript that returns a string (nil on error).
    private func evaluateForString(_ script: String) async -> String? {
        guard let webView else { return nil }
        return await withCheckedContinuation { continuation in
            webView.evaluateJavaScript(script) { result, _ in
                continuation.resume(returning: result as? String)
            }
        }
    }

    /// Encodes a Swift string as a safe JavaScript string literal (including the
    /// surrounding quotes) so arbitrary contents can't break out of the literal
    /// when interpolated into an `evaluateJavaScript` payload.
    static func jsStringLiteral(_ value: String) -> String {
        guard let data = try? JSONEncoder().encode(value),
              let json = String(data: data, encoding: .utf8)
        else {
            return "\"\""
        }
        return json
    }

    /// Fetches the caption tracks the player offers.
    func availableCaptionTracks() async -> [YouTubeCaptionTrack] {
        guard let json = await self.evaluateForString(Self.availableCaptionTracksScript),
              let data = json.data(using: .utf8),
              let entries = try? JSONSerialization.jsonObject(with: data) as? [[String: String]]
        else {
            return []
        }
        return entries.compactMap { entry in
            guard let code = entry["code"], !code.isEmpty,
                  let name = entry["name"], !name.isEmpty
            else {
                return nil
            }
            return YouTubeCaptionTrack(languageCode: code, displayName: name)
        }
    }

    /// Activates a caption track by preferred caption identifier (`vssId` when available, else language code), or turns captions off (nil).
    func setCaptionTrack(languageCode: String?) {
        self.webView?.evaluateJavaScript(Self.setCaptionTrackScript(languageCode: languageCode), completionHandler: nil)
    }

    static var availableCaptionTracksScript: String {
        """
        (function() {
            try {
                const player = document.getElementById('movie_player');
                if (!player) { return '[]'; }
                if (typeof player.loadModule === 'function') {
                    try { player.loadModule('captions'); } catch (e) {}
                }

                function textFrom(value) {
                    if (!value) { return ''; }
                    if (typeof value === 'string') { return value; }
                    if (value.simpleText) { return value.simpleText; }
                    if (Array.isArray(value.runs)) {
                        return value.runs.map(function(run) { return run.text || ''; }).join('');
                    }
                    return '';
                }

                function playerResponse() {
                    if (typeof player.getPlayerResponse === 'function') {
                        try {
                            const response = player.getPlayerResponse();
                            if (response) { return response; }
                        } catch (e) {}
                    }
                    return window.ytInitialPlayerResponse || null;
                }

                function responseCaptionTracks() {
                    const response = playerResponse();
                    const renderer = response && response.captions && response.captions.playerCaptionsTracklistRenderer;
                    return (renderer && renderer.captionTracks) || [];
                }

                let tracks = [];
                if (typeof player.getOption === 'function') {
                    try { tracks = player.getOption('captions', 'tracklist') || []; } catch (e) { tracks = []; }
                }
                if (!tracks.length) { tracks = responseCaptionTracks(); }

                const seen = new Set();
                return JSON.stringify(tracks.map(function(track) {
                    const code = track.vssId || track.languageCode || '';
                    const name = textFrom(track.displayName) || textFrom(track.name) || track.languageName || code;
                    return { code: code, name: name };
                }).filter(function(track) {
                    if (!track.code || !track.name || seen.has(track.code)) { return false; }
                    seen.add(track.code);
                    return true;
                }));
            } catch (e) { return '[]'; }
        })();
        """
    }

    static func setCaptionTrackScript(languageCode: String?) -> String {
        if let languageCode {
            let codeLiteral = Self.jsStringLiteral(languageCode)
            return """
            (function() {
                const player = document.getElementById('movie_player');
                if (!player) { return; }
                const requested = \(codeLiteral);

                function playerResponse() {
                    if (typeof player.getPlayerResponse === 'function') {
                        try {
                            const response = player.getPlayerResponse();
                            if (response) { return response; }
                        } catch (e) {}
                    }
                    return window.ytInitialPlayerResponse || null;
                }

                function responseCaptionTracks() {
                    const response = playerResponse();
                    const renderer = response && response.captions && response.captions.playerCaptionsTracklistRenderer;
                    return (renderer && renderer.captionTracks) || [];
                }

                let tracks = [];
                if (typeof player.getOption === 'function') {
                    try { tracks = player.getOption('captions', 'tracklist') || []; } catch (e) { tracks = []; }
                }
                if (!tracks.length) { tracks = responseCaptionTracks(); }
                const selected = tracks.find(function(track) {
                    return track && (track.vssId === requested || track.languageCode === requested);
                }) || (requested.indexOf('.') !== -1 ? { vssId: requested } : { languageCode: requested });

                try { player.loadModule('captions'); } catch (e) {}
                try { player.setOption('captions', 'track', selected); } catch (e) {
                    try { player.setOption('captions', 'track', { languageCode: requested }); } catch (e2) {}
                }
            })();
            """
        }
        return """
        (function() {
            const player = document.getElementById('movie_player');
            if (!player) { return; }
            try { player.setOption('captions', 'track', {}); } catch (e) {}
            try { player.unloadModule('captions'); } catch (e) {}
        })();
        """
    }

    /// The storyboard spec string for the current video, read from the player
    /// response. Drives the ambient backdrop's fine-grained live color.
    ///
    /// Only returns a spec when the player response's own `videoId` matches
    /// `expectedVideoId` — `window.ytInitialPlayerResponse` is the page-load
    /// global and can still describe the *previous* video after a YouTube SPA
    /// auto-advance, which would tint the new page with the old video's colors.
    func storyboardSpec(expectedVideoId: String?) async -> String? {
        // JSON-encode the id into a safe JS string literal rather than raw
        // string interpolation, so a quote/backslash/newline can't break out of
        // the literal at the WKWebView trust boundary.
        let expectedLiteral = Self.jsStringLiteral(expectedVideoId ?? "")
        let script = """
        (function() {
            try {
                var expected = \(expectedLiteral);
                var response = null;
                var player = document.getElementById('movie_player');
                if (player && typeof player.getPlayerResponse === 'function') {
                    response = player.getPlayerResponse();
                }
                if (!response || !response.storyboards) {
                    response = window.ytInitialPlayerResponse;
                }
                if (!response || !response.storyboards) { return ''; }
                // Reject a response that describes a different video than the
                // one we're asking about (stale global after SPA navigation).
                var details = response.videoDetails;
                var responseId = details && details.videoId;
                if (expected && responseId && responseId !== expected) { return ''; }
                var sb = response.storyboards;
                var renderer = sb.playerStoryboardSpecRenderer
                    || sb.playerLiveStoryboardSpecRenderer;
                return (renderer && renderer.spec) || '';
            } catch (e) { return ''; }
        })();
        """
        guard let spec = await self.evaluateForString(script), !spec.isEmpty else {
            return nil
        }
        return spec
    }

    /// The language code of the player's active caption track (nil = off).
    func currentCaptionLanguageCode() async -> String? {
        let script = """
        (function() {
            try {
                const player = document.getElementById('movie_player');
                if (!player || typeof player.getOption !== 'function') { return ''; }
                const track = player.getOption('captions', 'track');
                return (track && (track.vssId || track.languageCode)) || '';
            } catch (e) { return ''; }
        })();
        """
        let code = await self.evaluateForString(script)
        return (code?.isEmpty == false) ? code : nil
    }

    /// Fetches the quality levels the player offers.
    func availableQualityLevels() async -> [String] {
        let script = """
        (function() {
            try {
                const player = document.getElementById('movie_player');
                if (!player || typeof player.getAvailableQualityLevels !== 'function') { return '[]'; }
                return JSON.stringify(player.getAvailableQualityLevels() || []);
            } catch (e) { return '[]'; }
        })();
        """
        guard let json = await self.evaluateForString(script),
              let data = json.data(using: .utf8),
              let levels = try? JSONSerialization.jsonObject(with: data) as? [String]
        else {
            return []
        }
        return levels
    }

    /// The player's current quality level.
    func currentQualityLevel() async -> String? {
        let script = """
        (function() {
            try {
                const player = document.getElementById('movie_player');
                if (!player || typeof player.getPlaybackQuality !== 'function') { return ''; }
                return player.getPlaybackQuality() || '';
            } catch (e) { return ''; }
        })();
        """
        let level = await self.evaluateForString(script)
        return (level?.isEmpty == false) ? level : nil
    }

    /// Requests a playback quality level.
    func setQualityLevel(_ level: String) {
        let script = """
        (function() {
            const player = document.getElementById('movie_player');
            if (!player) { return; }
            try { player.setPlaybackQualityRange('\(level)', '\(level)'); } catch (e) {
                try { player.setPlaybackQuality('\(level)'); } catch (e2) {}
            }
        })();
        """
        self.webView?.evaluateJavaScript(script, completionHandler: nil)
    }

    // MARK: Audio Tracks & Playback Speed

    /// Fetches the audio tracks (original and dubs) the player offers.
    ///
    /// `getAvailableAudioTracks()` returns player objects whose fields are
    /// minified; their public `getLanguageInfo()` carries a stable `id`
    /// ("ru.3"), a display `name`, and `isDefault` for the original track.
    func availableAudioTracks() async -> [YouTubeAudioTrack] {
        guard let json = await self.evaluateForString(Self.availableAudioTracksScript),
              let data = json.data(using: .utf8),
              let entries = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else {
            return []
        }
        return entries.compactMap { entry in
            guard let id = entry["id"] as? String, !id.isEmpty,
                  let name = entry["name"] as? String, !name.isEmpty
            else {
                return nil
            }
            return YouTubeAudioTrack(
                id: id,
                displayName: name,
                isOriginal: entry["isDefault"] as? Bool ?? false,
                isAutoDubbed: entry["isAutoDubbed"] as? Bool ?? false
            )
        }
    }

    static var availableAudioTracksScript: String {
        """
        (function() {
            try {
                const player = document.getElementById('movie_player');
                if (!player || typeof player.getAvailableAudioTracks !== 'function') { return '[]'; }
                const tracks = player.getAvailableAudioTracks() || [];
                const seen = new Set();
                return JSON.stringify(tracks.map(function(track) {
                    let info = null;
                    try { info = track && typeof track.getLanguageInfo === 'function' ? track.getLanguageInfo() : null; } catch (e) {}
                    const id = (info && info.id) || '';
                    return {
                        id: id,
                        name: (info && info.name) || id,
                        isDefault: !!(info && info.isDefault),
                        isAutoDubbed: !!(info && info.isAutoDubbed)
                    };
                }).filter(function(track) {
                    if (!track.id || seen.has(track.id)) { return false; }
                    seen.add(track.id);
                    return true;
                }));
            } catch (e) { return '[]'; }
        })();
        """
    }

    /// The language-track ID of the player's active audio track.
    func currentAudioTrackID() async -> String? {
        let script = """
        (function() {
            try {
                const player = document.getElementById('movie_player');
                if (!player || typeof player.getAudioTrack !== 'function') { return ''; }
                const track = player.getAudioTrack();
                const info = track && typeof track.getLanguageInfo === 'function' ? track.getLanguageInfo() : null;
                return (info && info.id) || '';
            } catch (e) { return ''; }
        })();
        """
        let id = await self.evaluateForString(script)
        return (id?.isEmpty == false) ? id : nil
    }

    /// Switches to the audio track with the given language-track ID.
    func setAudioTrack(id: String) {
        self.webView?.evaluateJavaScript(Self.setAudioTrackScript(id: id), completionHandler: nil)
    }

    static func setAudioTrackScript(id: String) -> String {
        let idLiteral = Self.jsStringLiteral(id)
        return """
        (function() {
            try {
                const player = document.getElementById('movie_player');
                if (!player || typeof player.getAvailableAudioTracks !== 'function'
                    || typeof player.setAudioTrack !== 'function') { return; }
                const requested = \(idLiteral);
                const match = (player.getAvailableAudioTracks() || []).find(function(track) {
                    try { return track.getLanguageInfo().id === requested; } catch (e) { return false; }
                });
                if (match) { player.setAudioTrack(match); }
            } catch (e) {}
        })();
        """
    }

    /// Fetches the playback speeds the player offers.
    func availablePlaybackRates() async -> [Double] {
        let script = """
        (function() {
            try {
                const player = document.getElementById('movie_player');
                if (!player || typeof player.getAvailablePlaybackRates !== 'function') { return '[]'; }
                return JSON.stringify(player.getAvailablePlaybackRates() || []);
            } catch (e) { return '[]'; }
        })();
        """
        guard let json = await self.evaluateForString(script),
              let data = json.data(using: .utf8),
              let rates = try? JSONSerialization.jsonObject(with: data) as? [Double]
        else {
            return []
        }
        return rates.filter { $0.isFinite && $0 > 0 }
    }

    /// The player's current playback speed.
    func currentPlaybackRate() async -> Double? {
        let script = """
        (function() {
            try {
                const player = document.getElementById('movie_player');
                if (!player || typeof player.getPlaybackRate !== 'function') { return ''; }
                return String(player.getPlaybackRate());
            } catch (e) { return ''; }
        })();
        """
        guard let text = await self.evaluateForString(script),
              let rate = Double(text),
              rate.isFinite, rate > 0
        else {
            return nil
        }
        return rate
    }

    /// Sets the playback speed through the player API (which keeps YouTube's
    /// own speed state in sync), falling back to the video element.
    func setPlaybackRate(_ rate: Double) {
        self.webView?.evaluateJavaScript(Self.setPlaybackRateScript(rate), completionHandler: nil)
    }

    static func setPlaybackRateScript(_ rate: Double) -> String {
        let clamped = rate.isFinite ? min(max(rate, 0.0625), 16) : 1
        return """
        (function() {
            const rate = \(clamped);
            const player = document.getElementById('movie_player');
            if (player && typeof player.setPlaybackRate === 'function') {
                try { player.setPlaybackRate(rate); return; } catch (e) {}
            }
            const video = document.querySelector('#movie_player video') || document.querySelector('video');
            if (video) { video.playbackRate = rate; }
        })();
        """
    }

    /// Shows the system AirPlay picker for the watch page's video element.
    func showAirPlayPicker(at screenPoint: CGPoint? = nil) {
        guard let webView = self.webView else { return }
        AirPlayPickerAnchor.preparePicker(in: webView, at: screenPoint)
        webView.evaluateJavaScript(
            """
            (function() {
                const video = document.querySelector('#movie_player video') || document.querySelector('video');
                if (video && typeof video.webkitShowPlaybackTargetPicker === 'function') {
                    video.webkitShowPlaybackTargetPicker();
                }
            })();
            """,
            completionHandler: nil
        )
    }

    /// Sets the playback volume (0...1) on the video element and player API.
    func setVolume(_ volume: Double) {
        let clamped = volume.isFinite ? min(max(volume, 0), 1) : 1.0
        // A silent page (ADR-0074) is audible again: so are pages after it.
        if self.installsSilentDocuments {
            self.installsSilentDocuments = false
            if let webView = self.webView {
                self.refreshDocumentUserScripts(on: webView)
            }
        }
        self.webView?.evaluateJavaScript(
            """
            (function() {
                window.__spectoTargetVolume = \(clamped);
                if (typeof window.__spectoApplyTargetVolumeToAllMedia === 'function') {
                    window.__spectoApplyTargetVolumeToAllMedia();
                    return;
                }
                const video = document.querySelector('#movie_player video') || document.querySelector('video');
                if (video) {
                    if (\(clamped) <= 0) {
                        video.muted = true;
                        video.volume = 0;
                    } else {
                        video.volume = \(clamped);
                        video.muted = false;
                    }
                }
                const player = document.getElementById('movie_player');
                if (player && typeof player.setVolume === 'function') {
                    player.setVolume(\(Int((clamped * 100).rounded())));
                }
                if (player && \(clamped) <= 0 && typeof player.mute === 'function') {
                    try { player.mute(); } catch (e) {}
                } else if (player && typeof player.unMute === 'function') {
                    try { player.unMute(); } catch (e) {}
                }
            })();
            """,
            completionHandler: nil
        )
    }
}

// MARK: - Live window

/// The ends of a live stream's window for a seek: the ones the observer took from YouTube's
/// own player, where it has them, and the media element's seekable range where it doesn't
/// (see the observer's reading of the window in `observerScript`).
extension YouTubeWatchWebView {
    nonisolated static let firstSeekableScript =
        "(typeof window.__spectoLiveWindowEnd === 'number' && typeof window.__spectoLiveWindowStart === 'number'"
            + " ? window.__spectoLiveWindowStart : video.seekable.start(0))"
    nonisolated static let lastSeekableScript =
        "(typeof window.__spectoLiveWindowEnd === 'number' && typeof window.__spectoLiveWindowStart === 'number'"
            + " ? window.__spectoLiveWindowEnd : video.seekable.end(video.seekable.length - 1))"

    /// The bar's Live: YouTube's own jump to the broadcast's head, which lands where the stream
    /// can play. Returns false where the player has no such call, for the caller to seek to the
    /// window's end instead.
    nonisolated static let seekToLiveHeadScript = """
    (function() {
        const player = document.getElementById('movie_player');
        if (!player || typeof player.seekToLiveHead !== 'function') { return false; }
        player.seekToLiveHead();
        if (typeof player.playVideo === 'function') { player.playVideo(); }
        return true;
    })();
    """

    /// Jumps to the live head by YouTube's own call; false where the page has none.
    func seekToLiveHead() async -> Bool {
        guard let webView else { return false }
        return await withCheckedContinuation { continuation in
            webView.evaluateJavaScript(Self.seekToLiveHeadScript) { result, _ in
                continuation.resume(returning: result as? Bool == true)
            }
        }
    }
}
