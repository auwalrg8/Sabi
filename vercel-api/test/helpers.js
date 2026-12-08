// Shared test helpers (no tests in this file).
import { finalizeEvent, generateSecretKey, getPublicKey } from 'nostr-tools/pure';
import { sha256Hex } from '../lib/nip98.js';
import { createMemoryRateLimiter } from '../lib/rateLimit.js';

export const BASE = 'https://api.example.com/api';
export const NOW_MS = 1_800_000_000_000;
export const NOW_SEC = NOW_MS / 1000;

export function newKey() {
  const sk = generateSecretKey();
  return { sk, pubkey: getPublicKey(sk) };
}

/** Build a NIP-98 Authorization header value. */
export function nip98Header(sk, { url, method = 'POST', body = '', createdAt = NOW_SEC, kind = 27235, tags } = {}) {
  const eventTags = tags ?? [['u', url], ['method', method]];
  if (!tags && body) eventTags.push(['payload', sha256Hex(body)]);
  const event = finalizeEvent({ kind, created_at: createdAt, tags: eventTags, content: '' }, sk);
  return encodeEvent(event);
}

export function encodeEvent(event) {
  return `Nostr ${Buffer.from(JSON.stringify(event)).toString('base64')}`;
}

export function decodeHeader(header) {
  return JSON.parse(Buffer.from(header.slice(6), 'base64').toString('utf8'));
}

export function fakeStore() {
  const devices = new Map();
  const pubkeys = new Map();
  return {
    devices,
    pubkeys,
    async getDevice(token) {
      return devices.get(token) ?? null;
    },
    async getPubkeyDoc(pubkey) {
      return pubkeys.get(pubkey) ?? null;
    },
    async saveDevice({ fcmToken, pubkey, platform, appVersion, auth, previousOwner, nowIso }) {
      const prev = devices.get(fcmToken);
      devices.set(fcmToken, {
        nostrPubkey: pubkey, platform, appVersion, auth,
        createdAt: prev?.createdAt ?? nowIso, updatedAt: nowIso,
      });
      const owner = pubkeys.get(pubkey) ?? { tokens: [] };
      if (!owner.tokens.includes(fcmToken)) owner.tokens.push(fcmToken);
      if (auth === 'nip98') owner.signedAt = nowIso;
      pubkeys.set(pubkey, owner);
      if (previousOwner && pubkeys.has(previousOwner)) {
        const old = pubkeys.get(previousOwner);
        old.tokens = old.tokens.filter((t) => t !== fcmToken);
      }
    },
    async removeDevice(token, pubkey) {
      devices.delete(token);
      const owner = pubkeys.get(pubkey);
      if (owner) owner.tokens = owner.tokens.filter((t) => t !== token);
    },
  };
}

export function fakePush() {
  const sent = [];
  return {
    sent,
    async sendToPubkey(pubkey, notification) {
      sent.push({ pubkey, notification });
      return { success: true, sent: 1, failed: 0 };
    },
  };
}

export function fakeLog() {
  const lines = { info: [], warn: [], error: [] };
  return {
    lines,
    info: (l) => lines.info.push(JSON.parse(l)),
    warn: (l) => lines.warn.push(JSON.parse(l)),
    error: (l) => lines.error.push(JSON.parse(l)),
  };
}

export function makeDeps(overrides = {}) {
  return {
    store: fakeStore(),
    push: fakePush(),
    rateLimiter: createMemoryRateLimiter(),
    now: () => NOW_MS,
    log: fakeLog(),
    ...overrides,
  };
}

/** Build a core request; signs it with `sk` when given. */
export function makeReq(path, body, { sk, ip = '203.0.113.7', headers = {}, signOpts = {} } = {}) {
  const url = `${BASE}/${path}`;
  const rawBody = body === undefined ? '' : JSON.stringify(body);
  const h = { ...headers };
  if (sk) h.authorization = nip98Header(sk, { url, body: rawBody, ...signOpts });
  return { method: 'POST', url, headers: h, rawBody, ip };
}

export const TOKEN = 'fcm-token-' + 'a'.repeat(40);
export const TOKEN2 = 'fcm-token-' + 'b'.repeat(40);
