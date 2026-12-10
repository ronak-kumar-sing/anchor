let activeHost = '';
let currentState = null;

function extractHost(url) {
  try {
    const u = new URL(url);
    if (u.protocol !== 'http:' && u.protocol !== 'https:') return '';
    return u.hostname.toLowerCase().replace(/^www\./, '');
  } catch {
    return '';
  }
}

function hostMatches(host, list) {
  if (!host || !Array.isArray(list)) return false;
  return list.some((d) => {
    const clean = String(d || '').toLowerCase().replace(/^www\./, '');
    return clean && (host === clean || host.endsWith('.' + clean));
  });
}

function render() {
  if (!currentState) return;
  const conn = document.getElementById('connStatus');
  conn.textContent = currentState.connected ? 'ONLINE' : 'CACHED';

  document.getElementById('currentHost').textContent = activeHost || 'No active webpage';

  const isBlocked = hostMatches(activeHost, currentState.blockedDomains);
  const blockBtn = document.getElementById('blockSiteBtn');
  blockBtn.classList.toggle('active', isBlocked);
  blockBtn.disabled = !activeHost;
  document.getElementById('blockTag').textContent = isBlocked ? 'BLOCKED' : 'ALLOW';

  const isBlack = hostMatches(activeHost, currentState.bwDomains);
  const blackBtn = document.getElementById('blackSiteBtn');
  blackBtn.classList.toggle('active', isBlack);
  blackBtn.disabled = !activeHost;
  document.getElementById('blackTag').textContent = isBlack ? 'B&W ON' : 'OFF';

  const focusOn = Boolean(currentState.focusSessionActive);
  const focusBtn = document.getElementById('focusBtn');
  focusBtn.classList.toggle('active', focusOn);
  document.getElementById('focusTag').textContent = focusOn ? 'ACTIVE' : 'OFF';

  const alwaysBw = Boolean(currentState.alwaysBw);
  const bwBtn = document.getElementById('alwaysBwBtn');
  bwBtn.classList.toggle('active', alwaysBw);
  document.getElementById('alwaysBwTag').textContent = alwaysBw ? 'ON' : 'OFF';

  const tasks = currentState.topTasks || [];
  document.getElementById('tasksNote').textContent = tasks.length
    ? `Top priority: ${tasks[0]} (${currentState.activeTaskCount} active)`
    : 'No active Anchor tasks.';
}

function sendAction(payload) {
  chrome.runtime.sendMessage({ type: 'ANCHOR_ACTION', payload }, (state) => {
    if (state) {
      currentState = state;
      render();
    }
  });
}

document.addEventListener('DOMContentLoaded', async () => {
  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  activeHost = tab?.url ? extractHost(tab.url) : '';

  chrome.runtime.sendMessage({ type: 'ANCHOR_SYNC_NOW' }, (state) => {
    currentState = state || {};
    render();
  });

  document.getElementById('blockSiteBtn').addEventListener('click', () => {
    if (!activeHost || !currentState) return;
    const isBlocked = hostMatches(activeHost, currentState.blockedDomains);
    sendAction({ action: isBlocked ? 'unblock_domain' : 'block_domain', domain: activeHost });
  });

  document.getElementById('blackSiteBtn').addEventListener('click', () => {
    if (!activeHost) return;
    sendAction({ action: 'toggle_bw_domain', domain: activeHost });
  });

  document.getElementById('focusBtn').addEventListener('click', () => {
    sendAction({ action: 'toggle_focus', enabled: !currentState?.focusSessionActive });
  });

  document.getElementById('alwaysBwBtn').addEventListener('click', () => {
    sendAction({ action: 'toggle_bw', enabled: !currentState?.alwaysBw });
  });
});
