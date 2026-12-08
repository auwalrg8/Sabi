// NIP-98 HTTP Auth: https://github.com/nostr-protocol/nips/blob/master/98.md
import { createHash } from 'node:crypto';
import { verifyEvent } from 'nostr-tools/pure';
import { publicBaseUrl } from './config.js';

export const NIP98_KIND = 27235;
const MAX_HEADER_BYTES = 8 * 1024;
const MAX_CLOCK_SKEW_SEC = 60;
const REPLAY_TTL_SEC = 120;
const REPLAY_MAX_ENTRIES = 10000;

// Best-effort, per-instance replay cache: event id -> expiry (unix seconds).
const seenEvents = new Map();

export function sha256Hex(text) {
  return createHash('sha256').update(text, 'utf8').digest('hex');
}

/** Lowercase scheme + host, drop the fragment and a trailing slash, keep the query. */
export function normalizeUrl(value) {
  let url;
  try {
    url = new URL(value);
  } catch {
    return null;
  }
  let path = url.pathname;
  if (path.length > 1 && path.endsWith('/')) path = path.slice(0, -1);
  // WHATWG URL already lowercases the scheme and host.
  return `${url.protocol}//${url.host}${path}${url.search}`;
}

function tagValue(event, name) {
  const tag = event.tags.find((t) => Array.isArray(t) && t[0] === name);
  return tag && typeof tag[1] === 'string' ? tag[1] : null;
}

function decodeHeader(authorization) {
  const match = /^Nostr\s+([A-Za-z0-9+/_-]+={0,2})\s*$/i.exec(authorization);
  if (!match) return null;
  try {
    const event = JSON.parse(Buffer.from(match[1], 'base64').toString('utf8'));
    return event && typeof event === 'object' && !Array.isArray(event) ? event : null;
  } catch {
    return null;
  }
}

function urlMatches(signedUrl, requestUrl) {
  const signed = normalizeUrl(signedUrl);
  const actual = normalizeUrl(requestUrl);
  if (!signed || !actual) return false;
  if (signed === actual) return true;

  const base = publicBaseUrl();
  if (!base) return false;
  const { pathname, search } = new URL(requestUrl);
  return signed === normalizeUrl(base.replace(/\/+$/, '') + pathname + search);
}

function rememberEvent(id, nowSec) {
  for (const [key, expiry] of seenEvents) {
    if (expiry > nowSec && seenEvents.size < REPLAY_MAX_ENTRIES) break;
    seenEvents.delete(key); // oldest first (Map keeps insertion order)
  }
  seenEvents.set(id, nowSec + REPLAY_TTL_SEC);
}

/**
 * Verify a NIP-98 Authorization header.
 * @returns {{ok: true, pubkey: string, eventId: string} | {ok: false, reason: string}}
 */
export function verifyNip98({ authorization, url, method, rawBody, nowSec }) {
  if (typeof authorization !== 'string' || authorization.length === 0) {
    return { ok: false, reason: 'missing_header' };
  }
  if (Buffer.byteLength(authorization) > MAX_HEADER_BYTES) {
    return { ok: false, reason: 'header_too_large' };
  }

  const event = decodeHeader(authorization);
  if (!event) return { ok: false, reason: 'malformed_header' };
  if (!Array.isArray(event.tags) || typeof event.content !== 'string' ||
      !Number.isInteger(event.created_at) || !/^[0-9a-f]{64}$/.test(event.pubkey)) {
    return { ok: false, reason: 'malformed_event' };
  }
  if (event.kind !== NIP98_KIND) return { ok: false, reason: 'wrong_kind' };

  let valid = false;
  try {
    valid = verifyEvent(event);
  } catch {
    valid = false;
  }
  if (!valid) return { ok: false, reason: 'bad_signature' };

  if (Math.abs(nowSec - event.created_at) > MAX_CLOCK_SKEW_SEC) {
    return { ok: false, reason: 'expired' };
  }

  const signedUrl = tagValue(event, 'u');
  if (!signedUrl || !urlMatches(signedUrl, url)) return { ok: false, reason: 'url_mismatch' };

  const signedMethod = tagValue(event, 'method');
  if (!signedMethod || signedMethod.toUpperCase() !== String(method).toUpperCase()) {
    return { ok: false, reason: 'method_mismatch' };
  }

  if (rawBody) {
    const payload = tagValue(event, 'payload');
    if (!payload) return { ok: false, reason: 'payload_missing' };
    if (payload !== sha256Hex(rawBody)) return { ok: false, reason: 'payload_mismatch' };
  }

  const expiry = seenEvents.get(event.id);
  if (expiry && expiry > nowSec) return { ok: false, reason: 'replay' };
  rememberEvent(event.id, nowSec);

  return { ok: true, pubkey: event.pubkey, eventId: event.id };
}
