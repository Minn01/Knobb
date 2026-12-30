"use strict";

const APP = "com.knobb.Knobb";
const $ = (id) => document.getElementById(id);
const native = (message) => browser.runtime.sendNativeMessage(APP, message);
const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

async function showSite() {
  const [tab] = await browser.tabs.query({ active: true, currentWindow: true });
  let url;
  try { url = new URL(tab.url); } catch { return; }
  if (url.protocol !== "http:" && url.protocol !== "https:") return;

  const host = url.hostname.replace(/^www\./, "");
  const key = "volume:" + host;
  $("site-name").textContent = host;
  $("site").hidden = false;

  // No answer means the content script isn't on the page, so the slider would do nothing.
  const isAllowed = await browser.tabs.sendMessage(tab.id, { type: "ping" }).catch(() => false);
  $("volume-row").hidden = !isAllowed;
  $("blocked").hidden = !!isAllowed;

  const saved = await browser.storage.local.get(key);
  const showVolume = (value) => {
    $("volume").value = value;
    $("percent").textContent = value + "%";
  };
  showVolume(Math.round((saved[key] ?? 1) * 100));
  $("volume").addEventListener("input", () => {
    const value = Number($("volume").value);
    showVolume(value);
    browser.storage.local.set({ [key]: value / 100 });
  });

  let isMuted = !!tab.mutedInfo?.muted;
  const showMute = () => {
    $("mute").textContent = isMuted ? "Muted" : "Mute";
    $("mute").setAttribute("aria-pressed", isMuted);
    $("mute").setAttribute("aria-label", "Mute this tab");
  };
  showMute();
  $("mute").addEventListener("click", async () => {
    await browser.tabs.update(tab.id, { muted: !isMuted });
    isMuted = !isMuted;
    showMute();
  });
}

async function showScenes() {
  let state;
  try { state = await native({ type: "scenes" }); } catch { state = null; }
  const scenes = state?.scenes ?? [];
  $("scenes").replaceChildren(...scenes.map((scene) => {
    const button = document.createElement("button");
    button.type = "button";
    button.className = "scene";
    button.textContent = scene.name;
    button.setAttribute("aria-pressed", !!scene.active);
    button.addEventListener("click", async () => {
      await native({ type: "applyScene", id: scene.id });
      await wait(300);
      await showScenes();
    });
    return button;
  }));
  $("open").hidden = !!state?.running;
  $("note").hidden = !!state?.running && scenes.length > 0;
  $("note").textContent = state?.running ? "Save a scene in Knobb and it shows up here." : "Knobb isn't running.";
}

$("open").addEventListener("click", async () => {
  await native({ type: "openKnobb" }).catch(() => {});
  await wait(1500);
  await showScenes();
});

showSite();
showScenes();
