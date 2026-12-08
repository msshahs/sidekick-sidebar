// Sidekick Sidebar Bridge: lets the Sidekick Sidebar Mac app open tabs as tab-bar-free windows and hear what happens to them.
// Safety: it only ever touches windows it created (tracked below) or tabs opened FROM those windows, plus a window
// holding nothing but New Tab pages (moved beside its sidebar, or closed at startup). The user's normal Chrome windows
// with pages are never moved, read or closed.

const HOST = "dev.sidebarapp.bridge";
let port = null;
// key (the sidebar's tab id) -> { windowId, tabId }. Kept in session storage so a service-worker restart keeps it.
let byKey = {};
// Paused (Pause Sidekick Sidebar): our tabs live in one normal window and nothing new is taken over. Kept in local
// storage, so it lasts across Chrome restarts until the app says Resume.
let paused = false;
const ready = Promise.all([chrome.storage.session.get("byKey"), chrome.storage.local.get("paused")])
  .then(([r, p]) => { byKey = r.byKey || {}; paused = p.paused === true; });
const persist = () => chrome.storage.session.set({ byKey });
const keyForTab = (tabId) => Object.keys(byKey).find((k) => byKey[k].tabId === tabId);
const keyForWindow = (windowId) => Object.keys(byKey).find((k) => byKey[k].windowId === windowId);

// Taking over tabs: only real web pages. Never javascript: or data: URLs, even if a message asks.
const safeURL = (u) => { try { return ["http:", "https:"].includes(new URL(u).protocol); } catch { return false; } };
// Opening what the user typed in the sidebar: web pages, and Chrome's own pages (chrome://extensions, about:blank,
// view-source:, file:). Still never javascript: or data:.
const openableURL = (u) => { try { return ["http:", "https:", "chrome:", "chrome-extension:", "about:", "view-source:", "file:"].includes(new URL(u).protocol); } catch { return false; } };
const bounds = (b) => b && ["left", "top", "width", "height"].every((k) => Number.isFinite(b[k]))
  ? { left: Math.round(b.left), top: Math.round(b.top), width: Math.round(b.width), height: Math.round(b.height) } : {};
const send = (msg) => { try { port?.postMessage(msg); } catch { /* app went away; reconnect handles it */ } };

// A random id for this Chrome profile, so the sidebar can keep separate Spaces per Chrome profile.
// Kept in sync storage when available, so reinstalling the extension keeps the same id.
const profileId = (async () => {
  const fromSync = await chrome.storage.sync.get("profileId").catch(() => ({}));
  const fromLocal = await chrome.storage.local.get("profileId");
  const id = fromSync.profileId || fromLocal.profileId || crypto.randomUUID();
  await chrome.storage.local.set({ profileId: id });
  await chrome.storage.sync.set({ profileId: id }).catch(() => {});
  return id;
})();

// When the Sidekick Sidebar app isn't running, the helper exits at once. Retry gently (2s, 4s, 8s, then every 10s),
// and mark the failure as handled so Chrome doesn't fill the Errors page.
let retryDelay = 2000, retryTimer = null, lastTry = 0;
// The app says something at least every 20 s (a "ping"). A connection that has gone quiet for longer is stale (the
// app was replaced or stopped without hanging up): drop it and connect again.
let lastHeard = 0, appPings = false;
async function connect() {
  if (port) return;
  clearTimeout(retryTimer);
  lastTry = Date.now();
  // Hello must be the first message: anything sent before it can't be matched to this profile (that's why the
  // sidebar missed which profile was in front right after Chrome started).
  const profile = await profileId;
  if (port) return;
  try { port = chrome.runtime.connectNative(HOST); } catch { port = null; return scheduleRetry(); }
  lastHeard = Date.now();
  port.onMessage.addListener((msg) => {
    retryDelay = 2000; // a message means the app is really there
    lastHeard = Date.now();
    if (msg?.type === "ping") { appPings = true; return; }
    // The helper keeps this connection open while the app is away and says when it's back: say hello again then.
    if (msg?.type === "app") return sayHello(profile);
    if (msg?.type === "app-gone") { appPings = false; return; }
    if (msg?.type === "waiting") return;
    ready.then(() => handle(msg)).catch((e) => send({ type: "error", message: String(e) }));
  });
  port.onDisconnect.addListener(() => {
    void chrome.runtime.lastError; // expected when the app is closed: not an error
    port = null;
    scheduleRetry();
  });
  sayHello(profile); // an older helper connects to the app at once and never says "app"
}
function sayHello(profile) {
  send({ type: "hello", browser: "chrome", version: chrome.runtime.getManifest().version, profile });
  ready.then(resync).then(reportFront).then(reportStartup);
}

// Focus changes from before we were connected were lost: say now if one of this profile's windows is in front.
async function reportFront() {
  if (paused) return;
  const w = await chrome.windows.getLastFocused().catch(() => null);
  if (!w?.focused) return;
  const key = keyForWindow(w.id);
  send(key ? { type: "focused", key } : { type: "active", bounds: frameOf(w) });
}

// After (re)connecting, re-report every window we manage, so a restarted app knows its tabs again
// (otherwise Cmd+S can't resize them and their clicks/focus look unknown).
async function resync() {
  for (const [key, e] of Object.entries(byKey)) {
    const tab = await chrome.tabs.get(e.tabId).catch(() => null);
    if (!tab) { delete byKey[key]; continue; } // closed while the app was away
    send({ type: "live", key });
    send({ type: "updated", key, url: tab.url, title: tab.title, favIconUrl: tab.favIconUrl, loading: tab.status === "loading" });
  }
  await persist();
  // ...and which of them has focus, so the app's shortcuts (Cmd+S etc.) are active right away.
  const w = await chrome.windows.getLastFocused().catch(() => null);
  const key = w?.focused && !paused ? keyForWindow(w.id) : undefined;
  if (key) send({ type: "focused", key });
}
function scheduleRetry() {
  retryTimer = setTimeout(connect, retryDelay);
  retryDelay = Math.min(retryDelay * 2, 10000);
}
// Chrome puts idle extension workers to sleep, which also stops the timer above. This alarm wakes us every 30 s
// (Chrome's minimum) so the sidebar reconnects even if it was started much later than Chrome. It is created only if
// missing: creating it again at every worker start would push its next ring back each time.
chrome.alarms.get("reconnect").then((a) => { if (!a) chrome.alarms.create("reconnect", { periodInMinutes: 0.5 }); });
chrome.alarms.onAlarm.addListener((a) => { if (a.name === "reconnect") { dropIfStale(); connect(); } });
function dropIfStale() {
  if (!port || !appPings || Date.now() - lastHeard < 65000) return;
  try { port.disconnect(); } catch { /* already gone */ }
  port = null; appPings = false;
}
// Any sign of life in Chrome (a window focused or opened, a tab switched or opened) reconnects right away if the app
// is back: Chrome may hold back timers and alarms while it sits in the background, but never these events.
const wake = () => { dropIfStale(); if (!port && Date.now() - lastTry > 3000) connect(); };
chrome.windows.onFocusChanged.addListener(wake);
chrome.windows.onCreated.addListener(wake);
chrome.tabs.onActivated.addListener(wake);
chrome.tabs.onCreated.addListener(wake);

async function handle(msg) {
  if (!msg || typeof msg.type !== "string") return;
  const entry = typeof msg.key === "string" ? byKey[msg.key] : undefined;
  switch (msg.type) {
    case "open": { // show this tab: focus its window if it's live, otherwise open it
      if (paused) { // paused: our tabs are normal tabs, so show it as one (a new one opens as a normal tab)
        if (entry) {
          try { await chrome.tabs.update(entry.tabId, { active: true }); await chrome.windows.update(entry.windowId, { focused: true }); return; }
          catch { delete byKey[msg.key]; }
        }
        if (!openableURL(msg.url)) return send({ type: "error", key: msg.key, message: "refused URL" });
        const t = await chrome.tabs.create({ url: msg.url, active: true });
        byKey[msg.key] = { windowId: t.windowId, tabId: t.id };
        await persist();
        return send({ type: "live", key: msg.key });
      }
      if (entry) {
        try { await chrome.windows.update(entry.windowId, { focused: true, ...bounds(msg.bounds) }); return send({ type: "focused", key: msg.key }); }
        catch { delete byKey[msg.key]; } // window was closed meanwhile; open a fresh one
      }
      if (!openableURL(msg.url)) return send({ type: "error", key: msg.key, message: "refused URL" });
      const w = await chrome.windows.create({ url: msg.url, type: "popup", focused: true, ...bounds(msg.bounds) });
      byKey[msg.key] = { windowId: w.id, tabId: w.tabs[0].id };
      await persist();
      send({ type: "live", key: msg.key });
      closeStartupWindows();
      // Chrome announces the focus change before we've recorded this window as ours, so say it explicitly.
      return send({ type: "focused", key: msg.key });
    }
    case "close": {
      if (!entry) return;
      delete byKey[msg.key]; await persist();
      // The tab, not its window: while paused a window holds several of our tabs (a sidebar window closes with its tab).
      try { await chrome.tabs.remove(entry.tabId); } catch { /* already gone */ }
      return;
    }
    case "go": { // command bar: load a new page in this tab (web pages only)
      if (!entry || !openableURL(msg.url)) return send({ type: "error", key: msg.key, message: "go: refused" });
      try { await chrome.tabs.update(entry.tabId, { url: msg.url }); await chrome.windows.update(entry.windowId, { focused: true }); }
      catch (e) { send({ type: "error", key: msg.key, message: "go: " + e }); }
      return;
    }
    case "place": { // sidebar shown/hidden: move/resize without stealing focus
      if (entry && !paused) { try { await chrome.windows.update(entry.windowId, bounds(msg.bounds)); } catch { /* closed */ } }
      return;
    }
    case "fit": { // a plain New Tab window just got its own sidebar: put it beside it at once. Never a window with pages.
      if (paused) return;
      const w = await chrome.windows.getLastFocused({ populate: true }).catch(() => null);
      if (w?.type === "normal" && w.state !== "fullscreen" && isEmptyWindow(w)) {
        await chrome.windows.update(w.id, { state: "normal", ...bounds(msg.bounds) }).catch(() => {});
        // Its New Tab pages are watched like new tabs, so a page typed into one is taken over right there: a profile
        // opened in a running Chrome makes its first window before this worker hears of it (no onCreated/onStartup).
        await freshReady;
        for (const t of w.tabs) fresh.add(t.id);
        await saveFresh();
      }
      return;
    }
    case "navigate": {
      if (!entry) return send({ type: "error", key: msg.key, message: "navigate: unknown tab" });
      const fn = { back: "goBack", forward: "goForward", reload: "reload" }[msg.action];
      if (fn) { try { await chrome.tabs[fn](entry.tabId); } catch (e) { send({ type: "error", key: msg.key, message: fn + ": " + e }); } }
      return;
    }
    case "pause":
      return (switching = switching.then(() => pause(Array.isArray(msg.keys) ? msg.keys : [])));
    case "resume":
      return (switching = switching.then(() => resume(msg.bounds || {}, msg.focus)));
    case "list":
      return send({ type: "state", keys: Object.keys(byKey) });
  }
}

// Pause and Resume run one at a time, in the order the app asked.
let switching = Promise.resolve();
const windowOf = async (tabId) => {
  const tab = await chrome.tabs.get(tabId).catch(() => null);
  return tab && (await chrome.windows.get(tab.windowId).catch(() => null));
};

// Pause: every tab in one of our sidebar windows moves, alive (never closed or reloaded), into ONE normal window,
// in sidebar order. Chrome can't tabs.move out of a popup window, so each tab first becomes its own normal window
// (windows.create with its tabId moves it) and then joins the first one. A tab that can't move stays where it is.
async function pause(keys) {
  paused = true;
  await chrome.storage.local.set({ paused: true });
  fresh.clear(); await saveFresh(); startupEmpty = []; startupPending = false;
  const order = [...keys.filter((k) => byKey[k]), ...Object.keys(byKey).filter((k) => !keys.includes(k))];
  let target = null;
  for (const key of order) {
    const e = byKey[key];
    const w = await windowOf(e.tabId);
    if (!w) continue;
    if (w.type === "normal") { e.windowId = w.id; target ??= w.id; continue; } // already a normal tab
    e.windowId = -1; // its sidebar window is about to close: that isn't the user closing the tab
    try {
      if (target === null) {
        const nw = await chrome.windows.create({ tabId: e.tabId, type: "normal", focused: true,
          left: w.left, top: w.top, width: w.width, height: w.height });
        target = nw.id;
      } else {
        await chrome.windows.create({ tabId: e.tabId, type: "normal", focused: false });
        await chrome.tabs.move(e.tabId, { windowId: target, index: -1 });
      }
    } catch (err) { send({ type: "error", key, message: "pause: " + err }); }
    e.windowId = (await chrome.tabs.get(e.tabId).catch(() => null))?.windowId ?? w.id;
  }
  await persist();
  send({ type: "blurred" });
}

// Resume: each of our tabs that sits in a normal window gets its own sidebar window again (the same move, the
// other way). Tabs opened while paused aren't ours and stay where they are.
async function resume(boundsByKey, focusKey) {
  paused = false;
  await chrome.storage.local.set({ paused: false });
  for (const [key, e] of Object.entries(byKey)) {
    const w = await windowOf(e.tabId);
    if (!w || w.type !== "normal") continue; // gone, or already in its own sidebar window
    e.windowId = -1;
    try {
      await chrome.windows.create({ tabId: e.tabId, type: "popup", focused: false, ...bounds(boundsByKey[key]) });
    } catch (err) { send({ type: "error", key, message: "resume: " + err }); }
    e.windowId = (await chrome.tabs.get(e.tabId).catch(() => null))?.windowId ?? w.id;
  }
  await persist();
  const f = typeof focusKey === "string" ? byKey[focusKey] : undefined;
  if (f) { await chrome.windows.update(f.windowId, { focused: true }).catch(() => {}); send({ type: "focused", key: focusKey }); }
}

// Report changes to our tabs only.
chrome.tabs.onUpdated.addListener((tabId, change, tab) => ready.then(() => {
  const key = keyForTab(tabId);
  if (key && (change.url || change.title || change.favIconUrl || change.status)) {
    send({ type: "updated", key, url: tab.url, title: tab.title, favIconUrl: tab.favIconUrl, loading: tab.status === "loading" });
  }
}));

// Chrome sometimes swaps a tab for a pre-loaded copy (e.g. Google results) and gives it a new id.
// Follow the swap, or we'd lose track of the tab: no more updates, and commands to it would go nowhere.
chrome.tabs.onReplaced.addListener((addedTabId, removedTabId) => ready.then(async () => {
  const key = keyForTab(removedTabId);
  if (!key) return;
  byKey[key].tabId = addedTabId;
  await persist();
  const tab = await chrome.tabs.get(addedTabId).catch(() => null);
  if (tab) send({ type: "updated", key, url: tab.url, title: tab.title, favIconUrl: tab.favIconUrl, loading: tab.status === "loading" });
}));

// One of our tabs was closed in Chrome (while paused, one tab of the normal window; otherwise its whole window).
chrome.tabs.onRemoved.addListener((tabId) => ready.then(async () => {
  const key = keyForTab(tabId);
  if (!key || byKey[key].windowId === -1) return; // being moved by Pause/Resume, not closed
  delete byKey[key]; await persist();
  send({ type: "closed", key });
}));
// Dragged to another window: follow it.
chrome.tabs.onAttached.addListener((tabId, info) => ready.then(async () => {
  const key = keyForTab(tabId);
  if (key && byKey[key].windowId !== -1) { byKey[key].windowId = info.newWindowId; await persist(); }
}));

chrome.windows.onRemoved.addListener((windowId) => ready.then(async () => {
  const key = keyForWindow(windowId);
  if (!key) return;
  delete byKey[key]; await persist();
  send({ type: "closed", key }); // the user closed it in Chrome (Cmd+W)
}));

const frameOf = (w) => (w && Number.isFinite(w.left) ? { left: w.left, top: w.top, width: w.width, height: w.height } : undefined);

// Our pages that are out of sight: minimised, or full screen (in a Space of their own, where the sidebar can't be):
// their sidebars step aside until they're back.
const reportAway = () => chrome.windows.getAll().then((ws) => send({ type: "minimized",
  keys: ws.filter((w) => w.state === "minimized" || w.state === "fullscreen").map((w) => keyForWindow(w.id)).filter(Boolean) }));

// One of our windows was moved or resized (to another screen, say): the sidebars follow their pages. Not while it's
// full screen: that frame is the screen's, not one to fit beside a sidebar (fitting it would undo full screen).
chrome.windows.onBoundsChanged?.addListener((w) => ready.then(() => {
  const key = keyForWindow(w.id);
  if (!key || paused) return;
  reportAway();
  if (w.state !== "fullscreen") send({ type: "moved", key, bounds: { left: w.left, top: w.top, width: w.width, height: w.height } });
}));

chrome.windows.onFocusChanged.addListener((windowId) => ready.then(() => {
  if (paused) return send({ type: "blurred" }); // normal Chrome: the sidebar's shortcuts stay off
  const key = keyForWindow(windowId);
  send(key ? { type: "focused", key } : { type: "blurred" }); // blurred: another window or app took focus
  // Minimising a page moves focus: say which of ours are minimised now, so their sidebars go (and come back) with them.
  reportAway();
  // One of this profile's own windows came to the front: the sidebar shows this profile's Spaces.
  // Its frame says which screen it's on: a screen without a sidebar gets one for this profile.
  if (!key && windowId !== chrome.windows.WINDOW_ID_NONE) chrome.windows.get(windowId).then((w) => send({ type: "active", bounds: frameOf(w) }), () => send({ type: "active" }));
}));

// Taking over NEW tabs (the user chose this): a tab opened after we started, in a normal window,
// moves into the sidebar as soon as it shows a real web page. Cmd+click / window.open from our own
// windows go right away. Tabs the user already had are never moved; incognito is never touched.
let fresh = new Set(); // new normal-window tabs waiting for their first web page
const freshReady = chrome.storage.session.get("fresh").then((r) => { fresh = new Set(r.fresh || []); });
const saveFresh = () => chrome.storage.session.set({ fresh: [...fresh] });
const isNewTabPage = (u) => /^chrome:\/\/(newtab|new-tab-page)/.test(u || "");

async function adoptTab(tab, openerKey) {
  if (keyForTab(tab.id)) return;
  // Where it appears: its opener's window; or the plain window it was typed into, if that held only this tab (that
  // window sits beside its sidebar already, so the page doesn't jump).
  const src = openerKey ? null : await chrome.windows.get(tab.windowId, { populate: true }).catch(() => null);
  const ow = openerKey ? await chrome.windows.get(byKey[openerKey].windowId).catch(() => null)
    : src?.type === "normal" && src.state === "normal" && src.tabs.length === 1 ? src : null;
  const w = await chrome.windows.create({ tabId: tab.id, type: "popup", focused: true,
    ...(ow ? { left: ow.left, top: ow.top, width: ow.width, height: ow.height } : {}) });
  // Its page may have finished loading meanwhile (a local page does): announce it as it is now, before any update
  // about it can go out (an update for a tab the app doesn't know yet is dropped, and the row kept the address).
  const now = await chrome.tabs.get(tab.id).catch(() => tab);
  const key = "chrome-" + crypto.randomUUID();
  byKey[key] = { windowId: w.id, tabId: tab.id };
  send({ type: "adopted", key, openerKey, url: now.pendingUrl || now.url, title: now.title });
  send({ type: "focused", key });
  await persist();
}

chrome.tabs.onCreated.addListener((tab) => Promise.all([ready, freshReady]).then(async () => {
  if (paused || tab.incognito || keyForTab(tab.id)) return;
  const openerKey = tab.openerTabId != null ? keyForTab(tab.openerTabId) : undefined;
  if (openerKey) return adoptTab(tab, openerKey); // link opened from one of our tabs
  const win = await chrome.windows.get(tab.windowId).catch(() => null);
  if (win?.type !== "normal") return;
  if (safeURL(tab.pendingUrl || tab.url)) return adoptTab(tab); // e.g. a link from Mail/Slack
  fresh.add(tab.id); await saveFresh(); // e.g. Cmd+T: wait until the user picks a page
}));

chrome.tabs.onUpdated.addListener((tabId, change, tab) => Promise.all([ready, freshReady]).then(async () => {
  if (paused || !fresh.has(tabId) || !safeURL(change.url || tab.url)) return;
  fresh.delete(tabId); await saveFresh();
  adoptTab(tab);
}));
chrome.tabs.onRemoved.addListener((tabId) => { if (fresh.delete(tabId)) saveFresh(); });

// Chrome's own startup tab exists before we wake up, so onCreated never fired for it: treat empty
// new-tab pages in normal windows as new too (they hold nothing yet, so nothing is lost by moving them).
// Like Arc, a start window holding only empty New Tab pages is replaced by the sidebar's last tab: we tell
// the app, it opens that tab, and then the empty window closes. Only windows that are still empty close.
let startupEmpty = [], startupPending = false;
const isEmptyWindow = (w) => w && !w.incognito && w.tabs.every((t) => isNewTabPage(t.url || t.pendingUrl));
chrome.runtime.onStartup.addListener(() => Promise.all([ready, freshReady]).then(async () => {
  connect();
  if (paused) return; // paused: Chrome's start window is the user's own
  for (const t of await chrome.tabs.query({ windowType: "normal" })) {
    if (!t.incognito && isNewTabPage(t.url || t.pendingUrl)) fresh.add(t.id);
  }
  await saveFresh();
  startupEmpty = (await chrome.windows.getAll({ populate: true, windowTypes: ["normal"] })).filter(isEmptyWindow).map((w) => w.id);
  startupPending = startupEmpty.length > 0;
  setTimeout(() => { startupEmpty = []; }, 15000); // the app didn't answer: leave Chrome's window alone
  reportStartup();
}));
function reportStartup() {
  if (!port || !startupPending) return; // not connected yet: connect() calls this again after hello
  startupPending = false;
  // The empty start window's frame: it becomes this profile's sidebar window, at the same place.
  const first = startupEmpty[0];
  chrome.windows.get(first).then((w) => send({ type: "startup", bounds: frameOf(w) }), () => send({ type: "startup" }));
}
async function closeStartupWindows() {
  const ids = startupEmpty; startupEmpty = [];
  for (const id of ids) {
    const w = await chrome.windows.get(id, { populate: true }).catch(() => null);
    if (isEmptyWindow(w)) await chrome.windows.remove(id).catch(() => {});
  }
}

// MV3 service workers only start on events; the startup listener above also makes Chrome wake us at launch.
chrome.runtime.onInstalled.addListener(() => connect());

connect();
