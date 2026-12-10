// BrowserSideKick Companion — service worker.
// Mirrors this Chrome profile's windows and tabs to the BrowserSideKick Mac app over a
// local WebSocket, and runs the commands the app sends back (open, focus, close tabs...).
// The app only accepts connections whose Origin is this extension's fixed ID.

// config.js is written by the app when it installs this extension; it holds a per-install
// token so that only this extension (not web pages) can drive the app.
importScripts("config.js");
const APP_URL = "ws://127.0.0.1:47831";
const BIND_HOST = "bind.browsersidekick.invalid";

let socket = null;
let snapshotTimer = null;
let pingTimer = null;

// ---------- identity ----------

async function identity() {
  const stored = await chrome.storage.local.get(["instanceId", "profileDir"]);
  let instanceId = stored.instanceId;
  if (!instanceId) {
    instanceId = crypto.randomUUID();
    await chrome.storage.local.set({ instanceId });
  }
  let email = "";
  try {
    const info = await chrome.identity.getProfileUserInfo({ accountStatus: "ANY" });
    email = info.email || "";
  } catch (_) {}
  return { instanceId, profileDir: stored.profileDir || null, email, token: self.BSK_TOKEN || "" };
}

// ---------- connection ----------

function connect() {
  if (socket && (socket.readyState === WebSocket.OPEN || socket.readyState === WebSocket.CONNECTING)) return;
  try {
    socket = new WebSocket(APP_URL);
  } catch (_) {
    return;
  }
  socket.onopen = async () => {
    send({ type: "hello", version: chrome.runtime.getManifest().version, ...(await identity()) });
    sendSnapshot();
    clearInterval(pingTimer);
    // Traffic every 20s keeps the MV3 service worker alive while the app is running.
    pingTimer = setInterval(() => send({ type: "ping" }), 20000);
  };
  socket.onmessage = (event) => handleMessage(event.data);
  socket.onclose = () => {
    clearInterval(pingTimer);
    socket = null;
  };
  socket.onerror = () => {};
}

function send(obj) {
  if (socket && socket.readyState === WebSocket.OPEN) socket.send(JSON.stringify(obj));
}

// ---------- snapshots ----------

async function buildSnapshot() {
  const windows = await chrome.windows.getAll({ populate: true, windowTypes: ["normal"] });
  // Tab groups need the tabGroups permission; skip them if this copy doesn't have it yet.
  const groups = chrome.tabGroups ? await chrome.tabGroups.query({}) : [];
  return windows.map((w) => ({
    id: w.id,
    focused: w.focused,
    state: w.state,
    incognito: w.incognito,
    bounds: { left: w.left, top: w.top, width: w.width, height: w.height },
    groups: groups
      .filter((g) => g.windowId === w.id)
      .map((g) => ({ id: g.id, title: g.title || "", color: g.color || "grey", collapsed: !!g.collapsed })),
    tabs: (w.tabs || []).map((t) => ({
      id: t.id,
      index: t.index,
      url: t.url || t.pendingUrl || "",
      title: t.title || "",
      // Large inline data: favicons would bloat every snapshot; the app falls back to the site's own.
      favIconUrl: t.favIconUrl && !(t.favIconUrl.startsWith("data:") && t.favIconUrl.length > 4096) ? t.favIconUrl : "",
      active: t.active,
      pinned: t.pinned,
      audible: !!t.audible,
      groupId: t.groupId ?? -1,
    })),
  }));
}

function sendSnapshot() {
  clearTimeout(snapshotTimer);
  snapshotTimer = setTimeout(async () => {
    if (!socket || socket.readyState !== WebSocket.OPEN) return;
    send({ type: "snapshot", windows: await buildSnapshot() });
  }, 120);
}

// ---------- commands from the app ----------

async function focusTab(tabId) {
  const tab = await chrome.tabs.update(tabId, { active: true });
  await chrome.windows.update(tab.windowId, { focused: true });
  return tab;
}

const commands = {
  async openTab({ windowId, url, active = true, index }) {
    const props = { url, active };
    if (windowId != null) props.windowId = windowId;
    if (index != null) props.index = index;
    const tab = await chrome.tabs.create(props);
    if (active) await chrome.windows.update(tab.windowId, { focused: true });
    return { tabId: tab.id, windowId: tab.windowId };
  },
  async activateTab({ tabId }) {
    await focusTab(tabId);
    return {};
  },
  async moveTab({ tabId, windowId, index = -1 }) {
    await chrome.tabs.move(tabId, { windowId, index });
    await focusTab(tabId);
    return {};
  },
  async closeTabs({ tabIds }) {
    if (tabIds && tabIds.length) await chrome.tabs.remove(tabIds);
    return {};
  },
  async ungroupTabs({ tabIds }) {
    if (tabIds && tabIds.length) await chrome.tabs.ungroup(tabIds);
    return {};
  },
  async navigate({ tabId, url }) {
    await chrome.tabs.update(tabId, { url });
    await focusTab(tabId);
    return {};
  },
  async newWindow({ url, bounds, focused = true }) {
    const props = { focused, type: "normal" };
    if (url) props.url = url;
    if (bounds) Object.assign(props, bounds);
    const w = await chrome.windows.create(props);
    return { windowId: w.id, tabIds: (w.tabs || []).map((t) => t.id) };
  },
  async focusWindow({ windowId, bounds }) {
    // Keep full-screen and maximized windows as they are; only restore minimized ones.
    const w = await chrome.windows.get(windowId);
    const props = { focused: true };
    if (w.state === "minimized") props.state = "normal";
    if (bounds && (w.state === "normal" || w.state === "minimized")) Object.assign(props, bounds);
    await chrome.windows.update(windowId, props);
    return {};
  },
  // The app asks for this when it ships a newer copy of the extension's files.
  async reload() {
    setTimeout(() => chrome.runtime.reload(), 100);
    return {};
  },
  async setBounds({ windowId, bounds }) {
    await chrome.windows.update(windowId, { state: "normal", ...bounds });
    return {};
  },
  async minimizeWindow({ windowId }) {
    await chrome.windows.update(windowId, { state: "minimized" });
    return {};
  },
  async requestSnapshot() {
    return { windows: await buildSnapshot() };
  },
};

async function handleMessage(raw) {
  let msg;
  try {
    msg = JSON.parse(raw);
  } catch (_) {
    return;
  }
  if (msg.type !== "cmd") return;
  const fn = commands[msg.cmd];
  if (!fn) return send({ type: "reply", id: msg.id, ok: false, error: `unknown command ${msg.cmd}` });
  try {
    const result = await fn(msg.args || {});
    send({ type: "reply", id: msg.id, ok: true, result });
  } catch (e) {
    send({ type: "reply", id: msg.id, ok: false, error: String(e && e.message ? e.message : e) });
  }
}

// ---------- profile binding ----------
// The app opens https://bind.browsersidekick.invalid/?profile=<dir> with
// `--profile-directory=<dir>`, which tells this extension which Chrome profile it lives in.

async function maybeBind(tabId, url) {
  if (!url) return;
  let u;
  try {
    u = new URL(url);
  } catch (_) {
    return;
  }
  if (u.hostname !== BIND_HOST) return;
  const profileDir = u.searchParams.get("profile");
  if (profileDir) {
    await chrome.storage.local.set({ profileDir });
    send({ type: "hello", version: chrome.runtime.getManifest().version, ...(await identity()) });
  }
  try {
    await chrome.tabs.remove(tabId);
  } catch (_) {}
}

// ---------- events ----------

chrome.tabs.onCreated.addListener((tab) => {
  maybeBind(tab.id, tab.pendingUrl || tab.url);
  sendSnapshot();
});
chrome.tabs.onUpdated.addListener((tabId, change) => {
  if (change.url) maybeBind(tabId, change.url);
  if (change.url || change.title || change.favIconUrl || change.status === "complete" || "audible" in change || "pinned" in change || "groupId" in change) {
    sendSnapshot();
  }
});
for (const ev of [
  chrome.tabs.onRemoved,
  chrome.tabs.onActivated,
  chrome.tabs.onMoved,
  chrome.tabs.onAttached,
  chrome.tabs.onDetached,
  chrome.windows.onCreated,
  chrome.windows.onRemoved,
  chrome.windows.onFocusChanged,
  chrome.windows.onBoundsChanged,
]) {
  ev.addListener(() => sendSnapshot());
}
if (chrome.tabGroups) {
  for (const ev of [chrome.tabGroups.onCreated, chrome.tabGroups.onUpdated, chrome.tabGroups.onRemoved, chrome.tabGroups.onMoved]) {
    ev.addListener(() => sendSnapshot());
  }
}

chrome.alarms.create("reconnect", { periodInMinutes: 0.5 });
chrome.alarms.onAlarm.addListener(() => connect());
chrome.runtime.onStartup.addListener(() => connect());
chrome.runtime.onInstalled.addListener(() => connect());
connect();
