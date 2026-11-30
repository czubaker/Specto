// Hands a YouTube or YouTube Music page that the browser is about to open to
// Specto, before the page loads (ADR-0059). Runs at document_start.
(function () {
  "use strict";

  var links = globalThis.SpectoLinks;
  var target = links.handoffURL(location.href);
  if (!target) {
    return;
  }
  // Following a link on YouTube itself keeps the user in the browser.
  if (links.isInternalReferrer(document.referrer)) {
    return;
  }
  // Reloading (or going back to) a page that was handed over is the way to
  // watch it here instead, so the tab stays.
  var navigation = performance.getEntriesByType("navigation")[0];
  if (navigation && (navigation.type === "reload" || navigation.type === "back_forward")) {
    chrome.runtime.sendMessage({ type: "stay" }, function () {
      void chrome.runtime.lastError;
    });
    return;
  }

  // Stop the page before any of it runs; the setting is only read
  // asynchronously.
  window.stop();
  chrome.storage.local.get({ paused: false }, function (settings) {
    if (settings.paused) {
      // Paused with the toolbar button: load the page after all, as a
      // reload, which this script leaves alone.
      location.reload();
      return;
    }
    showNotice();
    // The tab closes, or goes back, once Specto takes the focus: noted
    // before Specto opens, so it can't take the focus first.
    chrome.runtime.sendMessage({ type: "handedOff", url: location.href, canGoBack: history.length > 1 }, function () {
      void chrome.runtime.lastError;
      location.href = target;
    });
  });

  function showNotice() {
    var root = document.documentElement;
    if (!root) {
      root = document.appendChild(document.createElement("html"));
    }
    while (root.firstChild) {
      root.removeChild(root.firstChild);
    }

    var head = document.createElement("head");
    var title = document.createElement("title");
    title.textContent = chrome.i18n.getMessage("noticeTitle");
    head.appendChild(title);
    root.appendChild(head);

    var body = document.createElement("body");
    body.style.cssText = [
      "color-scheme: light dark",
      "margin: 0",
      "min-height: 100vh",
      "display: flex",
      "flex-direction: column",
      "align-items: center",
      "justify-content: center",
      "gap: 12px",
      "font: 15px/1.4 -apple-system, BlinkMacSystemFont, sans-serif",
      "text-align: center"
    ].join(";");

    var heading = document.createElement("h1");
    heading.style.cssText = "font-size: 20px; font-weight: 600; margin: 0";
    heading.textContent = chrome.i18n.getMessage("noticeTitle");
    body.appendChild(heading);

    var detail = document.createElement("p");
    detail.style.cssText = "margin: 0; max-width: 360px; opacity: 0.7";
    detail.textContent = chrome.i18n.getMessage("noticeDetail");
    body.appendChild(detail);

    var stay = document.createElement("a");
    stay.href = location.href;
    stay.textContent = chrome.i18n.getMessage("watchHere");
    stay.addEventListener("click", function (event) {
      event.preventDefault();
      chrome.runtime.sendMessage({ type: "stay" }, function () {
        void chrome.runtime.lastError;
        location.reload();
      });
    });
    body.appendChild(stay);

    root.appendChild(body);
  }
})();
