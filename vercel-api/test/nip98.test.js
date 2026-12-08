import { test } from 'node:test';
import assert from 'node:assert/strict';
import { verifyNip98, normalizeUrl } from '../lib/nip98.js';
import { BASE, NOW_SEC, newKey, nip98Header, encodeEvent, decodeHeader } from './helpers.js';

const url = `${BASE}/register-device`;
const body = JSON.stringify({ fcmToken: 'x'.repeat(30), platform: 'android' });

function verify(authorization, overrides = {}) {
  return verifyNip98({ authorization, url, method: 'POST', rawBody: body, nowSec: NOW_SEC, ...overrides });
}

test('valid event verifies and returns signer pubkey', () => {
  const { sk, pubkey } = newKey();
  const result = verify(nip98Header(sk, { url, body }));
  assert.equal(result.ok, true);
  assert.equal(result.pubkey, pubkey);
  assert.match(result.eventId, /^[0-9a-f]{64}$/);
});

test('URL comparison normalises host case and trailing slash, keeps query', () => {
  assert.equal(normalizeUrl('HTTPS://API.Example.com/api/x/'), 'https://api.example.com/api/x');
  assert.equal(normalizeUrl('https://a.com/p?q=1'), 'https://a.com/p?q=1');
  const { sk } = newKey();
  const header = nip98Header(sk, { url: 'HTTPS://API.EXAMPLE.COM/api/register-device/', body });
  assert.equal(verify(header).ok, true);
  assert.equal(verify(nip98Header(sk, { url: `${url}?a=1`, body })).reason, 'url_mismatch');
});

test('PUBLIC_BASE_URL is accepted as an alternative origin', () => {
  const { sk } = newKey();
  const header = nip98Header(sk, { url: 'https://push.sabi.example/api/register-device', body });
  assert.equal(verify(header).reason, 'url_mismatch');
  process.env.PUBLIC_BASE_URL = 'https://push.sabi.example/';
  try {
    const fresh = nip98Header(newKey().sk, { url: 'https://push.sabi.example/api/register-device', body });
    assert.equal(verify(fresh).ok, true);
  } finally {
    delete process.env.PUBLIC_BASE_URL;
  }
});

test('expired (>60 s old) is rejected', () => {
  const { sk } = newKey();
  assert.equal(verify(nip98Header(sk, { url, body, createdAt: NOW_SEC - 61 })).reason, 'expired');
  assert.equal(verify(nip98Header(sk, { url, body, createdAt: NOW_SEC - 60 })).ok, true);
});

test('too far in the future is rejected', () => {
  const { sk } = newKey();
  assert.equal(verify(nip98Header(sk, { url, body, createdAt: NOW_SEC + 61 })).reason, 'expired');
});

test('wrong URL is rejected', () => {
  const { sk } = newKey();
  assert.equal(verify(nip98Header(sk, { url: `${BASE}/unregister-device`, body })).reason, 'url_mismatch');
});

test('wrong method is rejected; method is case-insensitive', () => {
  const { sk } = newKey();
  assert.equal(verify(nip98Header(sk, { url, body, method: 'GET' })).reason, 'method_mismatch');
  assert.equal(verify(nip98Header(sk, { url, body, method: 'post' })).ok, true);
});

test('wrong payload hash is rejected', () => {
  const { sk } = newKey();
  const header = nip98Header(sk, { url, tags: [['u', url], ['method', 'POST'], ['payload', 'ab'.repeat(32)]] });
  assert.equal(verify(header).reason, 'payload_mismatch');
});

test('missing payload tag with a non-empty body is rejected', () => {
  const { sk } = newKey();
  const header = nip98Header(sk, { url, tags: [['u', url], ['method', 'POST']] });
  assert.equal(verify(header).reason, 'payload_missing');
  // ...but an empty body needs no payload tag
  const header2 = nip98Header(sk, { url, tags: [['u', url], ['method', 'POST']] });
  assert.equal(verify(header2, { rawBody: '' }).ok, true);
});

test('tampered content or signature is rejected', () => {
  const { sk } = newKey();
  const event = decodeHeader(nip98Header(sk, { url, body }));
  assert.equal(verify(encodeEvent({ ...event, content: 'tampered' })).reason, 'bad_signature');
  const badSig = event.sig.slice(0, -2) + (event.sig.endsWith('00') ? '11' : '00');
  assert.equal(verify(encodeEvent({ ...event, sig: badSig })).reason, 'bad_signature');
  const other = newKey();
  assert.equal(verify(encodeEvent({ ...event, pubkey: other.pubkey })).reason, 'bad_signature');
});

test('wrong kind is rejected', () => {
  const { sk } = newKey();
  assert.equal(verify(nip98Header(sk, { url, body, kind: 1 })).reason, 'wrong_kind');
});

test('malformed headers are rejected', () => {
  assert.equal(verify('Bearer abc').reason, 'malformed_header');
  assert.equal(verify('Nostr !!!notbase64').reason, 'malformed_header');
  assert.equal(verify(`Nostr ${Buffer.from('not json').toString('base64')}`).reason, 'malformed_header');
  assert.equal(verify(`Nostr ${Buffer.from('{"kind":27235}').toString('base64')}`).reason, 'malformed_event');
  assert.equal(verify('').reason, 'missing_header');
  assert.equal(verify(`Nostr ${'A'.repeat(9000)}`).reason, 'header_too_large');
});

test('replayed event is rejected', () => {
  const { sk } = newKey();
  const header = nip98Header(sk, { url, body });
  assert.equal(verify(header).ok, true);
  assert.equal(verify(header).reason, 'replay');
});
