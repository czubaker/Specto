import Foundation

/// The script a capturing web view runs on YouTube's watch page, before the page's own scripts.
///
/// It copies what the page's player appends to its source buffers (Media Source Extensions) to
/// the app, keeps the page silent, has the player pick H.264 and AAC, which a file the system's
/// player opens is made of, and at the picture height asked for.
package enum VideoCaptureScript {
    /// The name the page posts its messages under.
    package static let messageHandler = "spectoCapture"

    /// - Parameter height: the picture height the player is told the viewer prefers.
    package static func source(height: Int) -> String {
        self.template.replacingOccurrences(of: "__HEIGHT__", with: String(height))
    }

    /// Leads the player forward and returns the page's state as a JSON string, or `null` before
    /// the page's script is there.
    package static let step = "return window.__spectoCapture ? window.__spectoCapture.step() : null;"

    private static let template = """
    (() => {
      if (window.__spectoCapture) { return; }
      const handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.spectoCapture;
      if (!handler) { return; }
      const post = (message) => { try { handler.postMessage(message); } catch (error) {} };
      const capture = window.__spectoCapture = { buffers: 0, ended: false };

      // Silence: nothing of a download is to be heard.
      const muted = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, 'muted');
      const volume = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, 'volume');
      if (muted && volume) {
        Object.defineProperty(HTMLMediaElement.prototype, 'muted', {
          configurable: true, get() { return muted.get.call(this); }, set(_) { muted.set.call(this, true); },
        });
        Object.defineProperty(HTMLMediaElement.prototype, 'volume', {
          configurable: true, get() { return volume.get.call(this); }, set(_) { volume.set.call(this, 0); },
        });
        const play = HTMLMediaElement.prototype.play;
        HTMLMediaElement.prototype.play = function () { muted.set.call(this, true); return play.call(this); };
      }

      // The viewer's preferred quality, for this page alone: the stored one is left as it is.
      const qualityKey = 'yt-player-quality';
      const getItem = Storage.prototype.getItem;
      const setItem = Storage.prototype.setItem;
      Storage.prototype.getItem = function (key) {
        if (key === qualityKey) {
          const now = Date.now();
          return JSON.stringify({
            data: JSON.stringify({ quality: __HEIGHT__, previousQuality: __HEIGHT__ }),
            expiration: now + 86400000, creation: now,
          });
        }
        return getItem.call(this, key);
      };
      Storage.prototype.setItem = function (key, value) {
        // Nor does the speed a download plays at (`step`) become the viewer's.
        if (key === qualityKey || key === 'yt-player-playback-rate') { return; }
        return setItem.call(this, key, value);
      };

      // H.264 and AAC only.
      const acceptable = (type) => /avc1|mp4a/.test(String(type));
      const canPlay = HTMLMediaElement.prototype.canPlayType;
      HTMLMediaElement.prototype.canPlayType = function (type) { return acceptable(type) ? canPlay.call(this, type) : ''; };
      if (navigator.mediaCapabilities && navigator.mediaCapabilities.decodingInfo) {
        const decodingInfo = navigator.mediaCapabilities.decodingInfo.bind(navigator.mediaCapabilities);
        navigator.mediaCapabilities.decodingInfo = (config) => {
          const type = (config.video && config.video.contentType) || (config.audio && config.audio.contentType) || '';
          return acceptable(type)
            ? decodingInfo(config)
            : Promise.resolve({ supported: false, smooth: false, powerEfficient: false, configuration: config });
        };
      }

      const base64 = (bytes) => {
        let text = '';
        for (let i = 0; i < bytes.length; i += 0x8000) {
          text += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
        }
        return btoa(text);
      };

      // The prototype that holds a method, so that every buffer goes through the copy.
      const owner = (object, name) => {
        let prototype = object;
        while (prototype && !Object.prototype.hasOwnProperty.call(prototype, name)) {
          prototype = Object.getPrototypeOf(prototype);
        }
        return prototype;
      };
      const ids = new WeakMap();
      const patched = new WeakSet();
      const patchBuffers = (buffer) => {
        const appendOwner = owner(buffer, 'appendBuffer');
        if (!appendOwner || patched.has(appendOwner)) { return; }
        patched.add(appendOwner);
        const append = appendOwner.appendBuffer;
        appendOwner.appendBuffer = function (data) {
          // Posted only once the buffer took the data: the player offers refused data again.
          const result = append.call(this, data);
          const id = ids.get(this);
          if (id) {
            try {
              const bytes = data instanceof ArrayBuffer
                ? new Uint8Array(data)
                : new Uint8Array(data.buffer, data.byteOffset, data.byteLength);
              post({ t: 'data', id, d: base64(bytes) });
            } catch (error) {
              post({ t: 'error', message: String(error) });
            }
          }
          return result;
        };
        for (const name of ['abort', 'changeType']) {
          const methodOwner = owner(buffer, name);
          if (!methodOwner || typeof methodOwner[name] !== 'function') { continue; }
          const original = methodOwner[name];
          methodOwner[name] = function (...args) {
            const id = ids.get(this);
            if (id) { post({ t: 'abort', id }); }
            return original.apply(this, args);
          };
        }
      };

      for (const name of ['MediaSource', 'ManagedMediaSource']) {
        const source = window[name];
        if (!source) { continue; }
        const supported = source.isTypeSupported;
        source.isTypeSupported = function (type) { return acceptable(type) && supported.call(this, type); };
        const addOwner = owner(source.prototype, 'addSourceBuffer');
        if (addOwner && !patched.has(addOwner)) {
          patched.add(addOwner);
          const add = addOwner.addSourceBuffer;
          addOwner.addSourceBuffer = function (type) {
            const buffer = add.call(this, type);
            const id = ++capture.buffers;
            ids.set(buffer, id);
            patchBuffers(buffer);
            capture.ended = false;
            post({ t: 'buffer', id, mime: String(type) });
            return buffer;
          };
          const end = addOwner.endOfStream;
          if (typeof end === 'function') {
            addOwner.endOfStream = function (...args) { capture.ended = true; return end.apply(this, args); };
          }
        }
      }

      // Called by the app a few times a second: puts the playhead near the end of what is
      // buffered, so the player fetches on, and reports where the page is.
      capture.step = () => {
        const player = document.getElementById('movie_player');
        const video = document.querySelector('video.html5-main-video') || document.querySelector('video');
        const response = (player && player.getPlayerResponse && player.getPlayerResponse()) || window.ytInitialPlayerResponse || null;
        const details = (response && response.videoDetails) || {};
        const playability = (response && response.playabilityStatus) || {};
        const data = (player && player.getVideoData && player.getVideoData()) || {};
        const ad = !!(player && player.classList.contains('ad-showing'));
        const state = {
          ready: !!(player && video),
          videoId: data.video_id || details.videoId || null,
          status: playability.status || null,
          reason: playability.reason || null,
          length: Number(details.lengthSeconds) || 0,
          live: !!details.isLive,
          title: details.title || null,
          author: details.author || null,
          ad,
          ended: capture.ended,
          time: video ? video.currentTime : 0,
          duration: video && isFinite(video.duration) ? video.duration : 0,
          end: 0,
          paused: video ? video.paused : true,
          height: video ? video.videoHeight : 0,
        };
        if (!video || !player) { return JSON.stringify(state); }
        for (let i = 0; i < video.buffered.length; i++) {
          const start = video.buffered.start(i);
          const end = video.buffered.end(i);
          if (video.currentTime >= start - 0.5 && video.currentTime <= end + 0.1) { state.end = end; }
        }
        if (ad) {
          // An advertisement can sometimes be skipped, and plays out otherwise.
          const skip = document.querySelector('.ytp-skip-ad-button, .ytp-ad-skip-button, .ytp-ad-skip-button-modern');
          if (skip) { skip.click(); }
          // One that was paused (the app left the screen) would otherwise never end.
          if (video.paused && player.playVideo) { player.playVideo(); }
          return JSON.stringify(state);
        }
        const whole = state.duration > 0 && state.end >= state.duration - 0.3;
        if (whole || (state.duration > 0 && state.duration - video.currentTime < 4)) {
          // Never to the end: the page would go on to the next video.
          if (!video.paused) { video.pause(); }
        } else {
          if (video.paused && player.playVideo) { player.playVideo(); }
          // At twice the speed YouTube's server sends more of the video at a time: a
          // download is 1.2 to 1.9 times as fast (docs/api-discovery.md, 2026-12-25).
          if (player.setPlaybackRate && player.getPlaybackRate && player.getPlaybackRate() !== 2) { player.setPlaybackRate(2); }
          if (state.end - video.currentTime > 2) { video.currentTime = state.end - 0.5; }
        }
        return JSON.stringify(state);
      };
    })();
    """
}
