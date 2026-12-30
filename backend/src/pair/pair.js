"use strict";

const prepare = document.getElementById("prepare");
const handoff = document.getElementById("handoff");
const command = document.getElementById("command");
const copy = document.getElementById("copy");
const expires = document.getElementById("expires");
const notice = document.getElementById("notice");
const returnSite = document.getElementById("return-site");
const linkAnother = document.getElementById("link-another");
let receipt = null;

function inform(text, ok = false) {
  notice.textContent = text;
  notice.dataset.ok = String(ok);
}

function finish(linked, pair, site) {
  receipt = null;
  command.value = "";
  copy.disabled = true;
  handoff.hidden = true;
  prepare.hidden = linked;
  linkAnother.hidden = !linked;
  returnSite.hidden = !linked || !site;
  if (linked && site) {
    const target = new URL(site);
    target.hash = "linked=" + pair;
    returnSite.href = target.href;
  }
  inform(linked ? "Device linked." : "This code expired. Generate a new one.", linked);
}

function watchPairing(seconds, pair, site) {
  const end = Date.now() + seconds * 1000;
  function refresh() {
    if (receipt !== pair) return;
    const remaining = Math.max(0, Math.ceil((end - Date.now()) / 1000));
    if (!remaining) {
      expires.textContent = "Checking the final status…";
      return;
    }
    const clock = Math.floor(remaining / 60) + ":" + String(remaining % 60).padStart(2, "0");
    expires.textContent = "Valid for " + clock;
    setTimeout(refresh, 1000);
  }
  async function check() {
    if (receipt !== pair) return;
    try {
      const response = await fetch("/v1/pair/public/" + pair, {signal: AbortSignal.timeout(5000)});
      if (response.ok) {
        const data = await response.json();
        if (receipt !== pair) return;
        if (data.status === "linked") { finish(true, pair, site); return; }
        if (data.status === "expired") { finish(false); return; }
      }
    } catch {}
    if (receipt === pair && Date.now() >= end) { finish(false); return; }
    setTimeout(check, 3500);
  }
  refresh();
  setTimeout(check, 1500);
}

prepare.addEventListener("click", async () => {
  prepare.disabled = true;
  inform("");
  try {
    const response = await fetch("/v1/pair/public", {method: "POST"});
    if (response.status === 429) {
      inform("Pairing is busy. Please try again shortly.");
      return;
    }
    if (!response.ok) throw new Error("Pairing is temporarily unavailable.");
    const data = await response.json();
    if (!/^[0-9a-f]{48}$/.test(data.code) || !/^[0-9a-f]{32}$/.test(data.receipt)
        || !Number.isFinite(data.expires_in) || data.expires_in <= 0) {
      throw new Error("Pairing did not return a valid command.");
    }
    prepare.hidden = true;
    command.value = "/mw " + data.code;
    handoff.hidden = false;
    copy.disabled = false;
    copy.focus();
    receipt = data.receipt;
    watchPairing(data.expires_in, receipt, data.site);
  } catch {
    inform("Pairing is temporarily unavailable. Try again.");
  } finally {
    prepare.disabled = false;
  }
});
prepare.disabled = false;
linkAnother.addEventListener("click", () => {
  returnSite.hidden = true;
  linkAnother.hidden = true;
  prepare.hidden = false;
  inform("");
  prepare.focus();
});

copy.addEventListener("click", async () => {
  if (!command.value) return;
  try {
    await navigator.clipboard.writeText(command.value);
    inform("Command copied.", true);
  } catch {
    command.focus();
    command.select();
    inform("Command selected. Copy it to your clipboard.", true);
  }
});
