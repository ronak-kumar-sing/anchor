(() => {
  const STYLE_ID = 'anchor-focus-bw-style';

  function setGrayscale(enabled) {
    let style = document.getElementById(STYLE_ID);
    if (enabled) {
      if (!style) {
        style = document.createElement('style');
        style.id = STYLE_ID;
        style.textContent = 'html { filter: grayscale(100%) !important; }';
        (document.head || document.documentElement).appendChild(style);
      }
    } else if (style) {
      style.remove();
    }
  }

  function hostMatches(host, list) {
    if (!host || !Array.isArray(list)) return false;
    return list.some((d) => {
      const clean = String(d || '').toLowerCase().replace(/^www\./, '');
      return clean && (host === clean || host.endsWith('.' + clean));
    });
  }

  function applyState(state) {
    if (!state) return;
    const host = location.hostname.toLowerCase().replace(/^www\./, '');
    const bw = Boolean(state.effectiveMonochrome || hostMatches(host, state.bwDomains));
    setGrayscale(bw);
  }

  chrome.storage.local.get('anchor_ext_state', (data) => {
    applyState(data?.anchor_ext_state);
  });

  chrome.runtime.onMessage.addListener((msg) => {
    if (msg?.type === 'ANCHOR_APPLY_STATE') {
      if (typeof msg.bw === 'boolean') setGrayscale(msg.bw);
      else applyState(msg.state);
    }
  });
})();
