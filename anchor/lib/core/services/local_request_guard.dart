/// Decides which HTTP requests Anchor's loopback server answers.
///
/// Listening on 127.0.0.1 does not keep web pages out: any site open in a
/// browser on the same machine can call the server. The browser names that site
/// in the `Origin` header, so only requests without one (native MCP clients),
/// from a browser extension, or from a localhost page are answered. The `Host`
/// check stops DNS rebinding, where a site points its own domain at 127.0.0.1.
///
/// `whatsapp-bridge/security.js` applies the same rule. Change both together.
bool isAllowedLocalRequest({required String? host, required String? origin}) {
  final hostName = host == null ? null : Uri.tryParse('http://$host')?.host;
  if (!_loopbackNames.contains(hostName)) return false;
  if (origin == null) return true;

  final uri = Uri.tryParse(origin);
  if (uri == null) return false;
  if (_extensionSchemes.contains(uri.scheme)) return true;
  return (uri.scheme == 'http' || uri.scheme == 'https') &&
      _loopbackNames.contains(uri.host);
}

const _loopbackNames = {'127.0.0.1', 'localhost'};

const _extensionSchemes = {
  'chrome-extension',
  'moz-extension',
  'safari-web-extension',
};
