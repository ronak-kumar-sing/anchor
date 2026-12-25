// Decides which HTTP requests the bridge answers.
//
// Listening on 127.0.0.1 does not keep web pages out: any site open in a browser
// on the same machine can call the bridge and read group messages. The browser
// names that site in the Origin header, so only requests without one (the
// desktop app), from a browser extension, or from a localhost page are
// answered. The Host check stops DNS rebinding.
//
// lib/core/services/local_request_guard.dart applies the same rule. Change both
// together.

const LOOPBACK_NAMES = new Set(['127.0.0.1', 'localhost']);
const EXTENSION_PROTOCOLS = new Set([
  'chrome-extension:',
  'moz-extension:',
  'safari-web-extension:',
]);

function parse(url) {
  try {
    return new URL(url);
  } catch {
    return null;
  }
}

function isAllowedLocalRequest({ host, origin }) {
  const hostUrl = host ? parse(`http://${host}`) : null;
  if (!hostUrl || !LOOPBACK_NAMES.has(hostUrl.hostname)) return false;
  if (origin === undefined) return true;

  const url = parse(origin);
  if (!url) return false;
  if (EXTENSION_PROTOCOLS.has(url.protocol)) return true;
  return (
    (url.protocol === 'http:' || url.protocol === 'https:') &&
    LOOPBACK_NAMES.has(url.hostname)
  );
}

// Express middleware: refuse other origins, and send CORS headers for the rest.
function localOnly(req, res, next) {
  const { host, origin } = req.headers;
  if (!isAllowedLocalRequest({ host, origin })) {
    return res.status(403).json({ error: 'Origin not allowed' });
  }
  if (origin !== undefined) {
    res.header('Access-Control-Allow-Origin', origin);
    res.header('Vary', 'Origin');
  }
  res.header('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
  res.header('Access-Control-Allow-Headers', 'Content-Type');
  if (req.method === 'OPTIONS') return res.sendStatus(200);
  next();
}

module.exports = { isAllowedLocalRequest, localOnly };
