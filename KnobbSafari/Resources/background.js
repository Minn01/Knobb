// Tells Knobb which tabs are playing, and does what Knobb asks (show a tab, mute it).
// The page is persistent because Knobb has to be able to reach it at any time.
"use strict";

const APP = "com.knobb.Knobb";
let lastReport = "[]";
let isSyncing = false;
let needsSync = false;

function hostOf(url) {
  try {
    const { protocol, hostname } = new URL(url);
    return protocol === "http:" || protocol === "https:" ? hostname.replace(/^www\./, "") : "";
  } catch {
    return "";
  }
}

async function noisyTabs() {
  const tabs = await browser.tabs.query({});
  return tabs
    .filter((tab) => tab.audible || tab.mutedInfo?.muted)
    .map((tab) => ({ id: tab.id, title: tab.title ?? "", host: hostOf(tab.url), muted: !!tab.mutedInfo?.muted }));
}

async function run({ kind, tabID }) {
  if (kind === "show") {
    const tab = await browser.tabs.update(tabID, { active: true });
    const windowID = tab?.windowId ?? (await browser.tabs.get(tabID)).windowId;
    await browser.windows.update(windowID, { focused: true });
  } else {
    await browser.tabs.update(tabID, { muted: kind === "mute" });
  }
}

// `isHeartbeat` skips the message when nothing is playing and Knobb already knows.
async function sync(isHeartbeat = false) {
  if (isSyncing) {
    needsSync ||= !isHeartbeat;
    return;
  }
  isSyncing = true;
  try {
    const tabs = await noisyTabs();
    const report = JSON.stringify(tabs);
    if (isHeartbeat && report === "[]" && lastReport === "[]") return;
    const reply = await browser.runtime.sendNativeMessage(APP, { type: "tabs", tabs });
    lastReport = report;
    for (const command of reply?.commands ?? []) {
      // A tab can be closed before its command arrives.
      await run(command).catch(() => {});
      needsSync = true;
    }
  } catch (error) {
    console.warn("Knobb: sync failed", error);
  } finally {
    isSyncing = false;
    if (needsSync) {
      needsSync = false;
      setTimeout(sync, 200);
    }
  }
}

// Safari marks a tab as audible a moment after its media starts, so look twice.
function syncSoon() {
  setTimeout(sync, 200);
  setTimeout(sync, 1500);
}

browser.tabs.onUpdated.addListener((id, changes) => {
  if ("audible" in changes || "mutedInfo" in changes || "title" in changes || "url" in changes) sync(lastReport === "[]" && !("audible" in changes));
});
browser.tabs.onRemoved.addListener(() => syncSoon());
browser.runtime.onMessage.addListener((message) => {
  if (message?.type === "mediaChanged") syncSoon();
});

// Knobb pokes the extension through this port when it has something to ask.
function connect() {
  const port = browser.runtime.connectNative(APP);
  port.onMessage.addListener(() => sync());
  port.onDisconnect.addListener(() => setTimeout(connect, 5000));
}

connect();
sync();
setInterval(() => sync(true), 5000);
