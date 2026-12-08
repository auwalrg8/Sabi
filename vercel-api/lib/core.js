// Transport-independent request handling. Every handler takes
//   req  = {method, url, headers, rawBody, ip}
//   deps = {store, push, rateLimiter, now, log}
// and returns {status, body}. `store`/`push` are null when Firebase is not configured.
import { createHash } from 'node:crypto';
import { requireNip98 } from './config.js';
import { verifyNip98 } from './nip98.js';

const HOUR_MS = 60 * 60 * 1000;
const MAX_BODY_BYTES = 16 * 1024;
const MAX_SATS = 2.1e15;
const PUBKEY_RE = /^[0-9a-f]{64}$/;
const PLATFORMS = new Set(['android', 'ios', 'unknown']);

const LIMITS = {
  // Per-IP limits are loose because many Nigerian mobile users share carrier NAT IPs;
  // the per-pubkey limits are what stop someone spamming one user.
  registerIp: 60,
  registerPubkey: 10,
  unregisterIp: 60,
  webhookIp: 120,
  webhookPubkey: 10,
};

const GENERIC_NOTIFICATION = {
  title: 'Sabi Wallet',
  body: 'You have a new wallet update. Open Sabi to see it.',
  data: { type: 'payment_update' },
};

// ---------------------------------------------------------------------------
// helpers

const reply = (status, body) => ({ status, body });

const isPubkey = (value) => typeof value === 'string' && PUBKEY_RE.test(value);

export const prefix = (pubkey) => (typeof pubkey === 'string' ? pubkey.slice(0, 8) : null);

export function hashIp(ip) {
  return createHash('sha256').update(`sabi-ip:${ip || 'unknown'}`).digest('hex').slice(0, 16);
}

/** First x-forwarded-for entry, then x-real-ip. `headers` has lowercase keys. */
export function clientIp(headers) {
  const forwarded = headers['x-forwarded-for'];
  if (forwarded) return forwarded.split(',')[0].trim();
  return (headers['x-real-ip'] || '').trim() || 'unknown';
}

function logJson(deps, level, fields) {
  deps.log[level](JSON.stringify(fields));
}

function parseBody(rawBody) {
  if (rawBody.length > MAX_BODY_BYTES) return { error: reply(413, { error: 'body_too_large' }) };
  try {
    const body = JSON.parse(rawBody || '{}');
    if (body && typeof body === 'object' && !Array.isArray(body)) return { body };
  } catch {
    // fall through
  }
  return { error: reply(400, { error: 'invalid_json' }) };
}

/**
 * A present Authorization header must verify; it never falls back to unsigned.
 * Returns {signed: true, pubkey} | {signed: false} | {error}.
 */
function authenticate(req, deps) {
  const authorization = req.headers.authorization;
  if (authorization !== undefined) {
    const result = verifyNip98({
      authorization,
      url: req.url,
      method: req.method,
      rawBody: req.rawBody,
      nowSec: Math.floor(deps.now() / 1000),
    });
    if (!result.ok) return { error: reply(401, { error: 'invalid_auth', reason: result.reason }) };
    return { signed: true, pubkey: result.pubkey };
  }
  if (requireNip98()) return { error: reply(401, { error: 'auth_required' }) };
  return { signed: false };
}

async function overLimit(deps, key, limit) {
  const { allowed } = await deps.rateLimiter.hit(key, limit, HOUR_MS, deps.now());
  return !allowed;
}

const tooMany = () => reply(429, { error: 'rate_limited' });

function logUnsigned(deps, route, req, pubkey) {
  logJson(deps, 'warn', {
    event: 'unsigned_call',
    route,
    ip_hash: hashIp(req.ip),
    pubkey_prefix: prefix(pubkey),
  });
}

/** Shared preamble: method, body, auth. Returns {body, auth} or {error}. */
function begin(req, deps) {
  if (req.method !== 'POST') return { error: reply(405, { error: 'method_not_allowed' }) };
  const parsed = parseBody(req.rawBody || '');
  if (parsed.error) return parsed;
  const auth = authenticate(req, deps);
  if (auth.error) return auth;
  return { body: parsed.body, auth };
}

// ---------------------------------------------------------------------------
// POST /api/register-device

export async function registerDevice(req, deps) {
  const route = 'register-device';
  const start = begin(req, deps);
  if (start.error) return start.error;
  const { body, auth } = start;

  if (!auth.signed && (await overLimit(deps, `${route}:ip:${req.ip}`, LIMITS.registerIp))) {
    return tooMany();
  }

  const { fcmToken } = body;
  if (typeof fcmToken !== 'string' || fcmToken.length < 20 || fcmToken.length > 4096) {
    return reply(400, { error: 'invalid_fcm_token' });
  }
  const platform = body.platform === undefined ? 'unknown' : String(body.platform).toLowerCase();
  if (!PLATFORMS.has(platform)) return reply(400, { error: 'invalid_platform' });
  const appVersion = typeof body.appVersion === 'string' && /^[\w.+-]{1,32}$/.test(body.appVersion)
    ? body.appVersion
    : 'unknown';

  let pubkey;
  if (auth.signed) {
    pubkey = auth.pubkey;
    if (body.nostrPubkey !== undefined && body.nostrPubkey !== pubkey) {
      logJson(deps, 'info', {
        event: 'body_pubkey_ignored',
        route,
        signer_prefix: prefix(pubkey),
        body_prefix: prefix(body.nostrPubkey),
      });
    }
  } else {
    pubkey = body.nostrPubkey;
    if (!isPubkey(pubkey)) return reply(400, { error: 'invalid_pubkey' });
    logUnsigned(deps, route, req, pubkey);
    if (await overLimit(deps, `${route}:pubkey:${pubkey}`, LIMITS.registerPubkey)) return tooMany();
  }

  if (!deps.store) return reply(200, { success: true, message: 'Firebase not configured' });

  const device = await deps.store.getDevice(fcmToken);
  const previousOwner = device?.nostrPubkey && device.nostrPubkey !== pubkey ? device.nostrPubkey : null;

  if (!auth.signed) {
    const owner = await deps.store.getPubkeyDoc(pubkey);
    if (owner?.signedAt) return reply(403, { error: 'signed_registration_exists' });
    if (previousOwner && device.auth === 'nip98') return reply(403, { error: 'token_owned' });
  }

  await deps.store.saveDevice({
    fcmToken,
    pubkey,
    platform,
    appVersion,
    auth: auth.signed ? 'nip98' : 'unsigned',
    isNew: !device,
    previousOwner,
    nowIso: new Date(deps.now()).toISOString(),
  });

  logJson(deps, 'info', { event: 'device_registered', signed: auth.signed, pubkey_prefix: prefix(pubkey) });
  return reply(200, { success: true });
}

// ---------------------------------------------------------------------------
// POST /api/unregister-device

export async function unregisterDevice(req, deps) {
  const route = 'unregister-device';
  const start = begin(req, deps);
  if (start.error) return start.error;
  const { body, auth } = start;

  if (!auth.signed) {
    if (await overLimit(deps, `${route}:ip:${req.ip}`, LIMITS.unregisterIp)) return tooMany();
    logUnsigned(deps, route, req, body.nostrPubkey);
  }

  const { fcmToken } = body;
  if (typeof fcmToken !== 'string' || fcmToken.length < 20 || fcmToken.length > 4096) {
    return reply(400, { error: 'invalid_fcm_token' });
  }

  if (!deps.store) return reply(200, { success: true, message: 'Firebase not configured' });

  const device = await deps.store.getDevice(fcmToken);
  if (!device) return reply(200, { success: true });

  if (auth.signed && device.nostrPubkey !== auth.pubkey) return reply(403, { error: 'not_owner' });
  // A token registered with a signature can only be removed with a signature.
  if (!auth.signed && device.auth === 'nip98') return reply(403, { error: 'signature_required' });

  await deps.store.removeDevice(fcmToken, device.nostrPubkey);
  return reply(200, { success: true });
}

// ---------------------------------------------------------------------------
// POST /api/webhook/payment and /api/webhook/payment-failed

function parseSats(value) {
  const n = typeof value === 'string' && /^\d+$/.test(value) ? Number(value) : value;
  return Number.isSafeInteger(n) && n > 0 && n <= MAX_SATS ? n : null;
}

function formatNaira(value) {
  if (typeof value !== 'string' && typeof value !== 'number') return null;
  const text = String(value).replace(/,/g, '').trim();
  if (text === '') return null;
  const n = Number(text);
  if (!Number.isFinite(n)) return null;
  return n.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
}

/** Builds the notification for a signed self-notification. Only server-formatted numbers. */
export function buildPaymentNotification(kind, body, sats) {
  const amount = sats.toLocaleString('en-US');
  if (kind === 'failed') {
    return {
      title: '❌ Payment Failed',
      body: `A payment of ${amount} sats failed`,
      data: { type: 'payment-failed', amountSats: String(sats), isIncoming: 'false' },
    };
  }
  const incoming = body.isIncoming !== false;
  const naira = formatNaira(body.amountNaira);
  let text = incoming ? `You received ${amount} sats` : `You sent ${amount} sats`;
  if (incoming && naira !== null) text += ` (₦${naira})`;
  return {
    title: incoming ? '⚡ Payment Received!' : '💸 Payment Sent!',
    body: text,
    data: { type: 'payment', amountSats: String(sats), isIncoming: String(incoming) },
  };
}

async function paymentWebhook(kind, req, deps) {
  const route = kind === 'failed' ? 'webhook/payment-failed' : 'webhook/payment';
  const start = begin(req, deps);
  if (start.error) return start.error;
  const { body, auth } = start;

  // Both webhooks share one bucket so callers cannot double their budget.
  if (!auth.signed && (await overLimit(deps, `webhook:ip:${req.ip}`, LIMITS.webhookIp))) {
    return tooMany();
  }

  const pubkey = body.nostrPubkey;
  if (!isPubkey(pubkey)) return reply(400, { error: 'invalid_pubkey' });
  const sats = parseSats(body.amountSats);
  if (sats === null) return reply(400, { error: 'invalid_amount' });

  let notification;
  if (auth.signed) {
    if (auth.pubkey !== pubkey) return reply(403, { error: 'pubkey_mismatch' });
    notification = buildPaymentNotification(kind, body, sats);
  } else {
    logUnsigned(deps, route, req, pubkey);
    if (await overLimit(deps, `webhook:pubkey:${pubkey}`, LIMITS.webhookPubkey)) return tooMany();
    // Once this user's app has registered with a signature, it signs its webhooks too,
    // so unsigned pushes to that pubkey are refused even during the grace window.
    const owner = deps.store ? await deps.store.getPubkeyDoc(pubkey) : null;
    if (owner?.signedAt) return reply(403, { error: 'signature_required' });
    notification = GENERIC_NOTIFICATION;
  }

  if (!deps.push) {
    return reply(200, { success: false, sent: 0, failed: 0, message: 'Firebase not configured' });
  }
  const { success, sent, failed } = await deps.push.sendToPubkey(pubkey, notification);
  return reply(200, { success, sent, failed });
}

export const paymentReceived = (req, deps) => paymentWebhook('payment', req, deps);
export const paymentFailed = (req, deps) => paymentWebhook('failed', req, deps);
