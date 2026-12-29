"use strict";

const prepare = document.getElementById("prepare");
const handoff = document.getElementById("handoff");
const command = document.getElementById("command");
const copy = document.getElementById("copy");
const expires = document.getElementById("expires");
const notice = document.getElementById("notice");

function inform(text, ok = false) {
  notice.textContent = text;
  notice.dataset.ok = String(ok);
}

function showExpiry(seconds) {
  const end = Date.now() + seconds * 1000;
  function refresh() {
    const remaining = Math.max(0, Math.ceil((end - Date.now()) / 1000));
    if (!remaining) {
      command.value = "";
      copy.disabled = true;
      handoff.hidden = true;
      prepare.hidden = false;
      inform("This code expired. Generate a new one.");
      return;
    }
    const clock = Math.floor(remaining / 60) + ":" + String(remaining % 60).padStart(2, "0");
    expires.textContent = "Valid for " + clock;
    setTimeout(refresh, 1000);
  }
  refresh();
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
    if (!/^[0-9a-f]{48}$/.test(data.code) || !Number.isFinite(data.expires_in) || data.expires_in <= 0) {
      throw new Error("Pairing did not return a valid command.");
    }
    prepare.hidden = true;
    command.value = "/mw " + data.code;
    handoff.hidden = false;
    copy.disabled = false;
    copy.focus();
    showExpiry(data.expires_in);
  } catch {
    inform("Pairing is temporarily unavailable. Try again.");
  } finally {
    prepare.disabled = false;
  }
});
prepare.disabled = false;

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
