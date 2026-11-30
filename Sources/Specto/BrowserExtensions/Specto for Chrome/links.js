// Which links Specto opens, and the specto:// link that hands one over
// (ADR-0059). Plain ES5 without browser APIs, so the app's unit tests run it
// in JavaScriptCore against URLHandler (BrowserExtensionLinkTests): every link
// this hands over must be one Specto can open.
(function (root) {
  "use strict";

  var YOUTUBE_HOSTS = ["youtube.com", "www.youtube.com", "m.youtube.com"];
  var MUSIC_HOSTS = ["music.youtube.com"];
  // Pages that lead into YouTube without the user leaving it: following a
  // link from one of them keeps the user in the browser.
  var INTERNAL_HOSTS = YOUTUBE_HOSTS.concat(MUSIC_HOSTS, ["youtu.be", "accounts.google.com"]);
  var VIDEO_ID = /^[A-Za-z0-9_-]{1,64}$/;

  function split(href) {
    var match = /^https?:\/\/([^\/?#:@]+)(?::\d+)?(\/[^?#]*)?(\?[^#]*)?(#.*)?$/i.exec(href || "");
    if (!match) {
      return null;
    }
    return {
      host: match[1].toLowerCase(),
      parts: (match[2] || "/").split("/").filter(function (part) {
        return part.length > 0;
      }),
      query: match[3] ? match[3].slice(1) : ""
    };
  }

  function decode(value) {
    try {
      return decodeURIComponent(value);
    } catch (error) {
      return value;
    }
  }

  function param(query, name) {
    var pairs = query.split("&");
    for (var index = 0; index < pairs.length; index++) {
      var separator = pairs[index].indexOf("=");
      var key = separator < 0 ? pairs[index] : pairs[index].slice(0, separator);
      if (decode(key) === name) {
        return separator < 0 ? "" : decode(pairs[index].slice(separator + 1));
      }
    }
    return "";
  }

  function opensYouTubePage(url) {
    var first = (url.parts[0] || "").toLowerCase();
    if (first === "watch" && url.parts.length === 1) {
      return VIDEO_ID.test(param(url.query, "v"));
    }
    // Embeds of a playlist or of a channel's live stream, not of a video.
    if (first === "embed" && url.parts[1] === "videoseries") {
      return param(url.query, "list").length > 0;
    }
    if (first === "embed" && url.parts[1] === "live_stream") {
      return /^UC/.test(param(url.query, "channel"));
    }
    if (first === "shorts" || first === "live" || first === "embed") {
      return url.parts.length >= 2 && VIDEO_ID.test(url.parts[1]);
    }
    if (first === "playlist" && url.parts.length === 1) {
      return param(url.query, "list").length > 0;
    }
    if (first === "channel") {
      return url.parts.length >= 2 && /^UC/.test(url.parts[1]);
    }
    return false;
  }

  function opensMusicPage(url) {
    var first = (url.parts[0] || "").toLowerCase();
    if (first === "watch" && url.parts.length === 1) {
      return param(url.query, "v").length > 0;
    }
    if (first === "playlist" && url.parts.length === 1) {
      return param(url.query, "list").length > 0;
    }
    if (first === "browse") {
      // Albums, playlists and artists; other browse pages stay in the browser.
      return url.parts.length >= 2 && /^(MPRE|OLAK|VLPL|UC|MPLAUC)/.test(url.parts[1]);
    }
    if (first === "channel") {
      return url.parts.length >= 2 && /^UC/.test(url.parts[1]);
    }
    return false;
  }

  /** Whether Specto opens `href`: a video, song, playlist, album, artist or channel. */
  function opensInSpecto(href) {
    var url = split(href);
    if (!url) {
      return false;
    }
    if (YOUTUBE_HOSTS.indexOf(url.host) >= 0) {
      return opensYouTubePage(url);
    }
    if (MUSIC_HOSTS.indexOf(url.host) >= 0) {
      return opensMusicPage(url);
    }
    return false;
  }

  /** The specto:// link that opens `href` in Specto, or null when it doesn't. */
  function handoffURL(href) {
    return opensInSpecto(href) ? "specto://open?url=" + encodeURIComponent(href) : null;
  }

  /** Whether `referrer` is a YouTube page (or YouTube's sign-in), so the user was already browsing YouTube. */
  function isInternalReferrer(referrer) {
    var url = split(referrer);
    return url !== null && INTERNAL_HOSTS.indexOf(url.host) >= 0;
  }

  root.SpectoLinks = {
    opensInSpecto: opensInSpecto,
    handoffURL: handoffURL,
    isInternalReferrer: isInternalReferrer
  };
})(globalThis);
