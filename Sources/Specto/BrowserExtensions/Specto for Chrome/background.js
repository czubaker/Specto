// Tidies up after a hand-over and runs the toolbar button (ADR-0059).
"use strict";

// How soon after a hand-over Chrome must lose the focus for the tab to
// close. Specto comes forward within a second or two once Chrome may open it
// ("Always allow"). Until then Chrome asks "Open Specto?" in a prompt that
// belongs to the tab: if the focus goes elsewhere later, the user switched
// apps without answering, and closing the tab would take the prompt, and the
// link, with it. A tab that stays only shows the notice.
var PENDING_LIFETIME_MS = 5 * 1000;

chrome.runtime.onMessage.addListener(function (message, sender, sendResponse) {
  var tabId = sender.tab && sender.tab.id;
  if (typeof tabId !== "number") {
    return false;
  }
  if (message.type === "handedOff") {
    updatePending(function (pending) {
      pending[tabId] = { url: String(message.url || ""), canGoBack: message.canGoBack === true, at: Date.now() };
    }).then(sendResponse);
    return true;
  }
  if (message.type === "stay") {
    updatePending(function (pending) {
      delete pending[tabId];
    }).then(sendResponse);
    return true;
  }
  return false;
});

// Chrome as a whole lost the focus right after a hand-over: Specto opened.
// Its tabs aren't needed any more.
chrome.windows.onFocusChanged.addListener(function (windowId) {
  if (windowId !== chrome.windows.WINDOW_ID_NONE) {
    return;
  }
  var handedOff = {};
  updatePending(function (pending) {
    var now = Date.now();
    Object.keys(pending).forEach(function (tabId) {
      if (now - pending[tabId].at <= PENDING_LIFETIME_MS) {
        handedOff[tabId] = pending[tabId];
      }
      delete pending[tabId];
    });
  }).then(function () {
    Object.keys(handedOff).forEach(function (tabId) {
      var id = Number(tabId);
      var entry = handedOff[tabId];
      var done = function () {
        // The tab may be gone already.
        void chrome.runtime.lastError;
      };
      chrome.tabs.get(id, function (tab) {
        // Only a tab still on the page it handed over: one the user kept
        // using after cancelling Chrome's prompt is theirs.
        if (chrome.runtime.lastError || !tab || tab.url !== entry.url) {
          return;
        }
        if (entry.canGoBack) {
          chrome.tabs.goBack(id, done);
        } else {
          chrome.tabs.remove(id, done);
        }
      });
    });
  });
});

chrome.tabs.onRemoved.addListener(function (tabId) {
  updatePending(function (pending) {
    delete pending[tabId];
  });
});

// Session storage outlives the service worker between events; changes run
// one after another so they don't overwrite each other.
var pendingUpdates = Promise.resolve();

function updatePending(change) {
  pendingUpdates = pendingUpdates
    .then(function () {
      return chrome.storage.session.get({ pending: {} });
    })
    .then(function (stored) {
      var pending = stored.pending;
      var before = JSON.stringify(pending);
      change(pending);
      if (JSON.stringify(pending) !== before) {
        return chrome.storage.session.set({ pending: pending });
      }
    })
    .catch(function () {});
  return pendingUpdates;
}

// MARK: Toolbar button: pauses and resumes the hand-over.

chrome.action.onClicked.addListener(function () {
  chrome.storage.local.get({ paused: false }, function (settings) {
    var paused = !settings.paused;
    chrome.storage.local.set({ paused: paused }, function () {
      showState(paused);
    });
  });
});

chrome.runtime.onStartup.addListener(restoreState);
chrome.runtime.onInstalled.addListener(restoreState);

function restoreState() {
  chrome.storage.local.get({ paused: false }, function (settings) {
    showState(settings.paused);
  });
}

function showState(paused) {
  chrome.action.setBadgeText({ text: paused ? chrome.i18n.getMessage("badgeOff") : "" });
  chrome.action.setTitle({ title: chrome.i18n.getMessage(paused ? "actionResume" : "actionPause") });
}
