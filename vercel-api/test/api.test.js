// End-to-end through the Vercel Web-handler adapters, with Firebase unconfigured.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { newKey, nip98Header } from './helpers.js';

for (const name of ['FIREBASE_PROJECT_ID', 'FIREBASE_CLIENT_EMAIL', 'FIREBASE_PRIVATE_KEY']) delete process.env[name];
const register = await import('../api/register-device.js');
const payment = await import('../api/webhook/payment.js');
const health = await import('../api/health.js');

const url = 'https://x.vercel.app/api/register-device';
const body = JSON.stringify({ fcmToken: 't'.repeat(30), platform: 'android' });

test('signed register through the adapter; replay rejected', async () => {
  const { sk } = newKey();
  const authorization = nip98Header(sk, { url, body, createdAt: Math.floor(Date.now() / 1000) });
  const make = () => new Request(url, { method: 'POST', body, headers: { authorization } });
  const res = await register.POST(make());
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { success: true, message: 'Firebase not configured' });
  const replay = await register.POST(make());
  assert.equal(replay.status, 401);
  assert.deepEqual(await replay.json(), { error: 'invalid_auth', reason: 'replay' });
});

test('invalid JSON is 400 without leaking details', async () => {
  const res = await register.POST(new Request(url, { method: 'POST', body: '{bad' }));
  assert.equal(res.status, 400);
  assert.deepEqual(await res.json(), { error: 'invalid_json' });
});

test('OPTIONS is 204 with no CORS headers', () => {
  const res = register.OPTIONS();
  assert.equal(res.status, 204);
  assert.equal(res.headers.get('access-control-allow-origin'), null);
});

test('health reports version and requireNip98', async () => {
  process.env.REQUIRE_NIP98 = 'true';
  try {
    const res = health.GET();
    assert.deepEqual(await res.json(), { status: 'ok', version: '1.1.0', service: 'sabi-wallet-api', requireNip98: true });
  } finally {
    delete process.env.REQUIRE_NIP98;
  }
});

test('unsigned payment webhook without Firebase keeps the response shape', async () => {
  const res = await payment.POST(new Request('https://x.vercel.app/api/webhook/payment', {
    method: 'POST',
    headers: { 'x-forwarded-for': '1.2.3.4, 10.0.0.1' },
    body: JSON.stringify({ nostrPubkey: newKey().pubkey, amountSats: 5, description: 'hi' }),
  }));
  assert.equal(res.status, 200);
  const json = await res.json();
  assert.equal(json.success, false);
  assert.equal(json.sent, 0);
  assert.equal(json.failed, 0);
});
