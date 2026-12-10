const params = new URLSearchParams(location.search);
const domain = params.get('domain') || 'This site';
const reason = params.get('reason') || 'blocked';

document.getElementById('domainTitle').textContent = domain.toUpperCase();
if (reason === 'game_limit') {
  document.getElementById('badge').textContent = 'GAME TIMER LOCKED';
  document.getElementById('detailText').textContent =
    `${domain} is locked by your Anchor game timer / weekend-only rules.`;
} else {
  document.getElementById('detailText').textContent =
    `${domain} is locked by Anchor Focus Guard. Stay locked in on your top priority.`;
}

document.getElementById('backBtn').addEventListener('click', () => {
  chrome.tabs.getCurrent((tab) => {
    if (tab?.id != null) chrome.tabs.remove(tab.id);
    else window.close();
  });
});

document.getElementById('unlockBtn').addEventListener('click', () => {
  chrome.runtime.sendMessage(
    {
      type: 'ANCHOR_ACTION',
      payload: { action: 'temp_unlock', domain, minutes: 5 }
    },
    () => {
      if (domain && domain !== 'This site') {
        location.href = `https://${domain}`;
      }
    }
  );
});
