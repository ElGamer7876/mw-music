"use strict";

const getKey = document.getElementById("get-key");
const storageKey = "mw-music-pairing";

async function checkLink() {
  if (!getKey) return;
  const fragment = /^#linked=([0-9a-f]{32})$/.exec(location.hash);
  let receipt = fragment?.[1];
  if (fragment) history.replaceState(null, "", location.pathname + location.search);
  try { receipt ||= sessionStorage.getItem(storageKey); } catch {}
  if (!receipt || !/^[0-9a-f]{32}$/.test(receipt)) return;
  try {
    const url = new URL("/v1/pair/public/" + receipt, getKey.href);
    const response = await fetch(url, {credentials: "omit", referrerPolicy: "no-referrer"});
    if (!response.ok || (await response.json()).status !== "linked") return;
    getKey.hidden = true;
    document.getElementById("linked-notice").hidden = false;
    try { sessionStorage.setItem(storageKey, receipt); } catch {}
  } catch {}
}

const movedSections = new Map([
  ["#setup", "/setup/index.html#setup"],
  ["#local-music", "/setup/index.html#local-music"],
  ["#catalog", "/setup/index.html#catalog"],
  ["#installer-notice", "/download/index.html#installer-notice"],
  ["#versions", "/download/index.html#versions"],
  ["#creator-title", "/project/index.html#creator-title"],
]);

const movedSection = document.body.dataset.page === "home" && movedSections.get(location.hash);
if (movedSection) {
  location.replace(movedSection);
} else {
  checkLink();
}
