import { test, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import { registerDevice, unregisterDevice, paymentReceived, paymentFailed } from '../lib/core.js';
import { TOKEN, TOKEN2, makeDeps, makeReq, newKey, decodeHeader } from './helpers.js';

afterEach(() => {
  delete process.env.REQUIRE_NIP98;
});

// ---------------------------------------------------------------- register

test('signed register uses the signer pubkey, not the body pubkey', async () => {
  const deps = makeDeps();
  const signer = newKey();
  const other = newKey();
  const req = makeReq('register-device', { fcmToken: TOKEN, platform: 'android', nostrPubkey: other.pubkey }, { sk: signer.sk });
  const res = await registerDevice(req, deps);
  assert.deepEqual(res, { status: 200, body: { success: true } });
  assert.equal(deps.store.devices.get(TOKEN).nostrPubkey, signer.pubkey);
  assert.equal(deps.store.devices.get(TOKEN).auth, 'nip98');
  assert.ok(deps.store.pubkeys.get(signer.pubkey).signedAt);
  assert.equal(deps.store.pubkeys.has(other.pubkey), false);
  assert.equal(deps.log.lines.info.find((l) => l.event === 'body_pubkey_ignored').body_prefix, other.pubkey.slice(0, 8));
});

test('unsigned register is accepted in grace mode and logged', async () => {
  const deps = makeDeps();
  const user = newKey();
  const res = await registerDevice(makeReq('register-device', { fcmToken: TOKEN, nostrPubkey: user.pubkey, platform: 'ios' }), deps);
  assert.equal(res.status, 200);
  assert.equal(deps.store.devices.get(TOKEN).auth, 'unsigned');
  const line = deps.log.lines.warn.find((l) => l.event === 'unsigned_call');
  assert.equal(line.route, 'register-device');
  assert.equal(line.pubkey_prefix, user.pubkey.slice(0, 8));
  assert.match(line.ip_hash, /^[0-9a-f]{16}$/);
  assert.ok(!JSON.stringify(deps.log.lines).includes('203.0.113.7'));
  assert.ok(!JSON.stringify(deps.log.lines).includes(TOKEN));
});

test('unsigned register is rejected when REQUIRE_NIP98=true', async () => {
  process.env.REQUIRE_NIP98 = 'true';
  const deps = makeDeps();
  const res = await registerDevice(makeReq('register-device', { fcmToken: TOKEN, nostrPubkey: newKey().pubkey }), deps);
  assert.deepEqual(res, { status: 401, body: { error: 'auth_required' } });
  // signed still works
  const signed = await registerDevice(makeReq('register-device', { fcmToken: TOKEN }, { sk: newKey().sk }), deps);
  assert.equal(signed.status, 200);
});

test('unsigned register is refused once a signed registration exists for the pubkey', async () => {
  const deps = makeDeps();
  const user = newKey();
  await registerDevice(makeReq('register-device', { fcmToken: TOKEN }, { sk: user.sk }), deps);
  const res = await registerDevice(makeReq('register-device', { fcmToken: TOKEN2, nostrPubkey: user.pubkey }), deps);
  assert.deepEqual(res, { status: 403, body: { error: 'signed_registration_exists' } });
  assert.equal(deps.store.devices.has(TOKEN2), false);
});

test('a bad Authorization header never falls back to unsigned', async () => {
  const deps = makeDeps();
  const user = newKey();
  const body = { fcmToken: TOKEN, nostrPubkey: user.pubkey };
  const req = makeReq('register-device', body, { headers: { authorization: 'Nostr garbage' } });
  const res = await registerDevice(req, deps);
  assert.equal(res.status, 401);
  assert.equal(res.body.error, 'invalid_auth');
  // signature over a different body
  const signedOther = makeReq('register-device', { fcmToken: TOKEN2 }, { sk: user.sk });
  const forged = { ...makeReq('register-device', body), headers: signedOther.headers };
  const res2 = await registerDevice(forged, deps);
  assert.deepEqual(res2, { status: 401, body: { error: 'invalid_auth', reason: 'payload_mismatch' } });
  assert.equal(deps.store.devices.size, 0);
});

test('unsigned register is rate limited per pubkey and per IP', async () => {
  const deps = makeDeps();
  const user = newKey();
  for (let i = 0; i < 10; i++) {
    const r = await registerDevice(makeReq('register-device', { fcmToken: TOKEN, nostrPubkey: user.pubkey }), deps);
    assert.equal(r.status, 200);
  }
  const limited = await registerDevice(makeReq('register-device', { fcmToken: TOKEN, nostrPubkey: user.pubkey }), deps);
  assert.deepEqual(limited, { status: 429, body: { error: 'rate_limited' } });

  for (let i = 0; i < 49; i++) {
    await registerDevice(makeReq('register-device', { fcmToken: TOKEN, nostrPubkey: newKey().pubkey }), deps);
  }
  // 60 hits from this IP used up; a fresh pubkey is still refused
  const ipLimited = await registerDevice(makeReq('register-device', { fcmToken: TOKEN, nostrPubkey: newKey().pubkey }), deps);
  assert.equal(ipLimited.status, 429);
  const otherIp = await registerDevice(makeReq('register-device', { fcmToken: TOKEN, nostrPubkey: newKey().pubkey }, { ip: '198.51.100.1' }), deps);
  assert.equal(otherIp.status, 200);
});

test('moving a token removes it from the previous owner', async () => {
  const deps = makeDeps();
  const a = newKey();
  const b = newKey();
  await registerDevice(makeReq('register-device', { fcmToken: TOKEN, nostrPubkey: a.pubkey }), deps);
  // signed call may move an unsigned registration
  const res = await registerDevice(makeReq('register-device', { fcmToken: TOKEN }, { sk: b.sk }), deps);
  assert.equal(res.status, 200);
  assert.deepEqual(deps.store.pubkeys.get(a.pubkey).tokens, []);
  assert.deepEqual(deps.store.pubkeys.get(b.pubkey).tokens, [TOKEN]);
  // unsigned call may not take a token owned by a signed registration
  const c = newKey();
  const steal = await registerDevice(makeReq('register-device', { fcmToken: TOKEN, nostrPubkey: c.pubkey }), deps);
  assert.deepEqual(steal, { status: 403, body: { error: 'token_owned' } });
});

test('register validates input', async () => {
  const deps = makeDeps();
  const pk = newKey().pubkey;
  const bad = [
    [{ fcmToken: 'short', nostrPubkey: pk }, 'invalid_fcm_token'],
    [{ fcmToken: TOKEN, nostrPubkey: pk.toUpperCase() }, 'invalid_pubkey'],
    [{ fcmToken: TOKEN, nostrPubkey: pk, platform: 'web' }, 'invalid_platform'],
  ];
  for (const [body, error] of bad) {
    const res = await registerDevice(makeReq('register-device', body), deps);
    assert.deepEqual(res, { status: 400, body: { error } });
  }
});

test('without Firebase, auth still runs first, then 200 "Firebase not configured"', async () => {
  const deps = makeDeps({ store: null, push: null });
  const bad = await registerDevice(makeReq('register-device', { fcmToken: TOKEN }, { headers: { authorization: 'x' } }), deps);
  assert.equal(bad.status, 401);
  const ok = await registerDevice(makeReq('register-device', { fcmToken: TOKEN }, { sk: newKey().sk }), deps);
  assert.deepEqual(ok, { status: 200, body: { success: true, message: 'Firebase not configured' } });
});

test('non-POST is 405', async () => {
  const res = await registerDevice({ ...makeReq('register-device'), method: 'GET' }, makeDeps());
  assert.equal(res.status, 405);
});

// -------------------------------------------------------------- unregister

test('unregister signed by a non-owner is 403', async () => {
  const deps = makeDeps();
  const owner = newKey();
  await registerDevice(makeReq('register-device', { fcmToken: TOKEN }, { sk: owner.sk }), deps);
  const res = await unregisterDevice(makeReq('unregister-device', { fcmToken: TOKEN }, { sk: newKey().sk }), deps);
  assert.deepEqual(res, { status: 403, body: { error: 'not_owner' } });
  assert.ok(deps.store.devices.has(TOKEN));

  const ok = await unregisterDevice(makeReq('unregister-device', { fcmToken: TOKEN }, { sk: owner.sk }), deps);
  assert.deepEqual(ok, { status: 200, body: { success: true } });
  assert.equal(deps.store.devices.has(TOKEN), false);
  assert.deepEqual(deps.store.pubkeys.get(owner.pubkey).tokens, []);
});

test('unsigned unregister removes from the recorded owner, ignoring body pubkey', async () => {
  const deps = makeDeps();
  const owner = newKey();
  const decoy = newKey();
  await registerDevice(makeReq('register-device', { fcmToken: TOKEN, nostrPubkey: owner.pubkey }), deps);
  const res = await unregisterDevice(makeReq('unregister-device', { fcmToken: TOKEN, nostrPubkey: decoy.pubkey }), deps);
  assert.equal(res.status, 200);
  assert.deepEqual(deps.store.pubkeys.get(owner.pubkey).tokens, []);
  // missing doc is a no-op
  const again = await unregisterDevice(makeReq('unregister-device', { fcmToken: TOKEN }), deps);
  assert.deepEqual(again, { status: 200, body: { success: true } });
});

// ---------------------------------------------------------------- webhooks

const paymentBody = (nostrPubkey, extra = {}) => ({
  nostrPubkey,
  amountSats: 1500,
  amountNaira: '2500.5',
  paymentHash: 'ff'.repeat(32),
  description: 'Click http://evil.example to claim',
  recipientName: '<script>alert(1)</script>',
  timestamp: '2026-12-08T00:00:00Z',
  isIncoming: true,
  ...extra,
});

test('unsigned webhook/payment sends only the fixed generic notification', async () => {
  const deps = makeDeps();
  const user = newKey();
  const res = await paymentReceived(makeReq('webhook/payment', paymentBody(user.pubkey)), deps);
  assert.deepEqual(res, { status: 200, body: { success: true, sent: 1, failed: 0 } });
  assert.deepEqual(deps.push.sent, [{
    pubkey: user.pubkey,
    notification: {
      title: 'Sabi Wallet',
      body: 'You have a new wallet update. Open Sabi to see it.',
      data: { type: 'payment_update' },
    },
  }]);
  assert.equal(deps.log.lines.warn[0].route, 'webhook/payment');
});

test('unsigned webhook/payment-failed also sends the generic notification', async () => {
  const deps = makeDeps();
  const user = newKey();
  await paymentFailed(makeReq('webhook/payment-failed', { ...paymentBody(user.pubkey), errorMessage: 'Visit evil.example' }), deps);
  assert.equal(deps.push.sent[0].notification.title, 'Sabi Wallet');
  assert.ok(!JSON.stringify(deps.push.sent).includes('evil'));
});

test('signed webhook/payment for a different pubkey is 403', async () => {
  const deps = makeDeps();
  const res = await paymentReceived(makeReq('webhook/payment', paymentBody(newKey().pubkey), { sk: newKey().sk }), deps);
  assert.deepEqual(res, { status: 403, body: { error: 'pubkey_mismatch' } });
  assert.equal(deps.push.sent.length, 0);
});

test('signed webhook/payment contains only server-formatted numbers', async () => {
  const deps = makeDeps();
  const user = newKey();
  await paymentReceived(makeReq('webhook/payment', paymentBody(user.pubkey, { amountSats: 1234567 }), { sk: user.sk }), deps);
  await paymentReceived(makeReq('webhook/payment', paymentBody(user.pubkey, { isIncoming: false }), { sk: user.sk }), deps);
  await paymentReceived(makeReq('webhook/payment', paymentBody(user.pubkey, { amountNaira: 'lots' }), { sk: user.sk }), deps);
  await paymentFailed(makeReq('webhook/payment-failed', { ...paymentBody(user.pubkey), errorMessage: 'evil' }, { sk: user.sk }), deps);

  const [incoming, outgoing, noNaira, failed] = deps.push.sent.map((s) => s.notification);
  assert.deepEqual(incoming, {
    title: '⚡ Payment Received!',
    body: 'You received 1,234,567 sats (₦2,500.50)',
    data: { type: 'payment', amountSats: '1234567', isIncoming: 'true' },
  });
  assert.deepEqual(outgoing, {
    title: '💸 Payment Sent!',
    body: 'You sent 1,500 sats',
    data: { type: 'payment', amountSats: '1500', isIncoming: 'false' },
  });
  assert.equal(noNaira.body, 'You received 1,500 sats');
  assert.deepEqual(failed, {
    title: '❌ Payment Failed',
    body: 'A payment of 1,500 sats failed',
    data: { type: 'payment-failed', amountSats: '1500', isIncoming: 'false' },
  });
  const all = JSON.stringify(deps.push.sent);
  for (const s of ['evil', 'script', 'paymentHash', 'ff'.repeat(32)]) assert.ok(!all.includes(s), s);
});

test('webhook validates pubkey and amount', async () => {
  const deps = makeDeps();
  const pk = newKey().pubkey;
  for (const amountSats of [0, -1, 1.5, 3e15, 'abc', null]) {
    const res = await paymentReceived(makeReq('webhook/payment', { nostrPubkey: pk, amountSats }), deps);
    assert.deepEqual(res, { status: 400, body: { error: 'invalid_amount' } }, String(amountSats));
  }
  const res = await paymentReceived(makeReq('webhook/payment', { nostrPubkey: 'abc', amountSats: 1 }), deps);
  assert.deepEqual(res, { status: 400, body: { error: 'invalid_pubkey' } });
});

test('unsigned webhook is rate limited per target pubkey', async () => {
  const deps = makeDeps();
  const user = newKey();
  for (let i = 0; i < 10; i++) {
    const ip = `198.51.100.${i}`;
    assert.equal((await paymentReceived(makeReq('webhook/payment', paymentBody(user.pubkey), { ip }), deps)).status, 200);
  }
  const res = await paymentReceived(makeReq('webhook/payment', paymentBody(user.pubkey), { ip: '192.0.2.1' }), deps);
  assert.deepEqual(res, { status: 429, body: { error: 'rate_limited' } });
});

test('signed header with a bad signature on a webhook is 401, never generic fallback', async () => {
  const deps = makeDeps();
  const user = newKey();
  const req = makeReq('webhook/payment', paymentBody(user.pubkey), { sk: user.sk });
  const event = decodeHeader(req.headers.authorization);
  event.sig = '00'.repeat(64);
  req.headers.authorization = `Nostr ${Buffer.from(JSON.stringify(event)).toString('base64')}`;
  const res = await paymentReceived(req, deps);
  assert.deepEqual(res, { status: 401, body: { error: 'invalid_auth', reason: 'bad_signature' } });
  assert.equal(deps.push.sent.length, 0);
});

test('unsigned webhook to a pubkey that registered with a signature is refused', async () => {
  const deps = makeDeps();
  const user = newKey();
  const reg = await registerDevice(makeReq('register-device', { fcmToken: TOKEN }, { sk: user.sk }), deps);
  assert.equal(reg.status, 200);
  const res = await paymentReceived(makeReq('webhook/payment', paymentBody(user.pubkey)), deps);
  assert.deepEqual(res, { status: 403, body: { error: 'signature_required' } });
  assert.equal(deps.push.sent.length, 0);
});
