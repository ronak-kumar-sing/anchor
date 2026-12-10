const ANCHOR_BASE = 'http://127.0.0.1:8765';
const STATE_KEY = 'anchor_ext_state';

const DEFAULT_STATE = {
  ok: false,
  connected: false,
  blockerEnabled: true,
  focusSessionActive: false,
  alwaysBw: false,
  focusBlackAndWhite: true,
  effectiveMonochrome: false,
  blockedDomains: [],
  bwDomains: [],
  webGameDomains: ['poki.com', 'crazygames.com', 'roblox.com', 'chess.com', 'lichess.org', 'krunker.io', 'miniclip.com'],
  isGameBlockedNow: false,
  tempUnlockUntilMs: {},
  activeTaskCount: 0,
  topTasks: []
};

function extractHost(url) {
  try {
    const u = new URL(url);
    if (u.protocol !== 'http:' && u.protocol !== 'https:') return '';
    return u.hostname.toLowerCase().replace(/^www\./, '');
  } catch {
    return '';
  }
}

function hostMatches(host, domainList) {
  if (!host || !Array.isArray(domainList)) return false;
  return domainList.some((d) => {
    const clean = String(d || '').toLowerCase().replace(/^www\./, '');
    return clean && (host === clean || host.endsWith('.' + clean));
  });
}

function isTempUnlocked(host, state) {
  const map = state.tempUnlockUntilMs || {};
  const now = Date.now();
  const keys = [`web:${host}`, host];
  return keys.some((k) => Number(map[k] || 0) > now);
}

function checkBlockReason(url, state) {
  if (!state || state.blockerEnabled === false) return null;
  const host = extractHost(url);
  if (!host || host === '127.0.0.1' || host === 'localhost') return null;
  if (isTempUnlocked(host, state)) return null;
  if (hostMatches(host, state.blockedDomains)) return 'blocked';
  if (state.isGameBlockedNow && hostMatches(host, state.webGameDomains)) return 'game_limit';
  return null;
}

async function getCachedState() {
  const stored = await chrome.storage.local.get(STATE_KEY);
  return { ...DEFAULT_STATE, ...(stored[STATE_KEY] || {}) };
}

async function enforceOnTab(tabId, url, state) {
  if (!url) return;
  const reason = checkBlockReason(url, state);
  if (reason) {
    const host = extractHost(url);
    const blockedUrl = chrome.runtime.getURL(
      `blocked.html?domain=${encodeURIComponent(host)}&reason=${encodeURIComponent(reason)}`
    );
    if (!url.startsWith(blockedUrl)) {
      chrome.tabs.update(tabId, { url: blockedUrl }).catch(() => {});
    }
    return;
  }

  const host = extractHost(url);
  const bw = Boolean(state.effectiveMonochrome || hostMatches(host, state.bwDomains));
  chrome.tabs.sendMessage(tabId, { type: 'ANCHOR_APPLY_STATE', bw, state }).catch(() => {});
}

async function enforceAllOpenTabs(state) {
  const tabs = await chrome.tabs.query({});
  for (const tab of tabs) {
    if (tab.id != null && tab.url) {
      await enforceOnTab(tab.id, tab.url, state);
    }
  }
}

async function syncFromAnchor() {
  try {
    const res = await fetch(`${ANCHOR_BASE}/extension/state`, { cache: 'no-store' });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    const payload = await res.json();
    const merged = { ...DEFAULT_STATE, ...payload, connected: true };
    await chrome.storage.local.set({ [STATE_KEY]: merged });
    await enforceAllOpenTabs(merged);
    return merged;
  } catch {
    const cached = await getCachedState();
    const offlineState = { ...cached, connected: false };
    await chrome.storage.local.set({ [STATE_KEY]: offlineState });
    await enforceAllOpenTabs(offlineState);
    return offlineState;
  }
}

chrome.runtime.onInstalled.addListener(() => {
  chrome.alarms.create('anchor_sync', { periodInMinutes: 0.25 });
  syncFromAnchor();
});

chrome.runtime.onStartup.addListener(() => {
  chrome.alarms.create('anchor_sync', { periodInMinutes: 0.25 });
  syncFromAnchor();
});

chrome.alarms.onAlarm.addListener((alarm) => {
  if (alarm.name === 'anchor_sync') {
    syncFromAnchor();
  }
});

chrome.tabs.onUpdated.addListener(async (tabId, changeInfo, tab) => {
  if (changeInfo.url || changeInfo.status === 'loading') {
    const state = await getCachedState();
    await enforceOnTab(tabId, changeInfo.url || tab.url, state);
  }
});

chrome.tabs.onActivated.addListener(async ({ tabId }) => {
  const tab = await chrome.tabs.get(tabId).catch(() => null);
  if (tab && tab.url) {
    const state = await syncFromAnchor();
    await enforceOnTab(tabId, tab.url, state);
  }
});

chrome.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
  if (msg?.type === 'ANCHOR_SYNC_NOW') {
    syncFromAnchor().then(sendResponse);
    return true;
  }
  if (msg?.type === 'ANCHOR_ACTION') {
    fetch(`${ANCHOR_BASE}/extension/action`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(msg.payload || {})
    })
      .then((r) => r.json())
      .then(async (payload) => {
        const merged = { ...DEFAULT_STATE, ...payload, connected: true };
        await chrome.storage.local.set({ [STATE_KEY]: merged });
        await enforceAllOpenTabs(merged);
        sendResponse(merged);
      })
      .catch(async () => {
        sendResponse(await getCachedState());
      });
    return true;
  }
});
