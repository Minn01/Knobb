// Keeps this website's players at or below the volume chosen in Knobb's toolbar button.
// It only touches the volume of audio and video elements; nothing on the page is read or sent.
"use strict";

(() => {
  // An embedded player follows the website it's shown on, not the one it comes from.
  const origins = location.ancestorOrigins;
  const top = origins?.length ? origins[origins.length - 1] : location.origin;
  let site;
  try {
    site = new URL(top).hostname.replace(/^www\./, "");
  } catch {
    return;
  }
  if (!site) return;
  const key = "volume:" + site;

  let limit = 1;
  let corrections = 0;
  setInterval(() => (corrections = 0), 1000);

  function keepBelowLimit(media) {
    if (media.volume <= limit + 0.001) return;
    // A page that insists on its own volume wins, instead of the two fighting forever.
    if (++corrections > 50) return;
    media.volume = limit;
  }

  const isMedia = (target) => target instanceof HTMLMediaElement;
  let pending = 0;
  function tellKnobb() {
    clearTimeout(pending);
    pending = setTimeout(() => browser.runtime.sendMessage({ type: "mediaChanged" }).catch(() => {}), 100);
  }

  // Media events don't bubble, but they can be caught on the way down.
  for (const name of ["loadstart", "play", "volumechange"]) {
    document.addEventListener(name, (event) => { if (isMedia(event.target)) keepBelowLimit(event.target); }, true);
  }
  for (const name of ["playing", "pause", "ended", "emptied"]) {
    document.addEventListener(name, (event) => { if (isMedia(event.target)) tellKnobb(); }, true);
  }

  browser.storage.local.get(key).then((saved) => {
    limit = saved[key] ?? 1;
    document.querySelectorAll("audio, video").forEach(keepBelowLimit);
  });
  browser.storage.onChanged.addListener((changes, area) => {
    if (area !== "local" || !(key in changes)) return;
    limit = changes[key].newValue ?? 1;
    // Moving the slider sets the volume both ways; afterwards the player may go lower, not higher.
    document.querySelectorAll("audio, video").forEach((media) => { media.volume = limit; });
  });
  // Lets the toolbar button know that Knobb is allowed on this page.
  browser.runtime.onMessage.addListener((message) => {
    if (message?.type === "ping") return Promise.resolve(true);
  });
})();
