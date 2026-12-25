const test = require('node:test');
const assert = require('node:assert');
const { isAllowedLocalRequest, localOnly } = require('./security');

const HOST = '127.0.0.1:3847';

test('answers the desktop app, extensions and localhost pages', () => {
  for (const origin of [
    undefined,
    'chrome-extension://abcdef',
    'http://localhost:3000',
  ]) {
    assert.equal(isAllowedLocalRequest({ host: HOST, origin }), true, origin);
  }
});

test('refuses web pages and rebound host names', () => {
  for (const origin of [
    'https://example.com',
    'http://localhost.example.com',
    'null',
    '',
  ]) {
    assert.equal(isAllowedLocalRequest({ host: HOST, origin }), false, origin);
  }
  assert.equal(isAllowedLocalRequest({ host: 'attacker.example:3847' }), false);
  assert.equal(isAllowedLocalRequest({}), false);
});

test('a refused request never reaches the route', () => {
  let status;
  let reached = false;
  const res = {
    status(code) {
      status = code;
      return this;
    },
    json() {},
    header() {},
  };
  localOnly(
    { method: 'POST', headers: { host: HOST, origin: 'https://example.com' } },
    res,
    () => (reached = true),
  );
  assert.equal(status, 403);
  assert.equal(reached, false);
});
