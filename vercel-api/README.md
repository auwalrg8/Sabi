# Sabi push API (vercel-api)

Serverless push-notification API for Sabi Wallet, on Vercel's Node runtime
(ESM, Web-standard `Request`/`Response` handlers). It stores FCM device
tokens per Nostr pubkey in Firestore and sends pushes with `firebase-admin`.

Base URL used by the app: `https://vercel-api-one-sigma.vercel.app/api`

## Layout

| Path | Purpose |
|---|---|
| `api/*.js` | Thin Vercel adapters (`export async function POST(request)`, `OPTIONS`, `GET`) |
| `lib/core.js` | All endpoint logic; pure functions `(req, deps) -> {status, body}` |
| `lib/nip98.js` | NIP-98 header verification |
| `lib/rateLimit.js` | Fixed-window rate limiter (Firestore, in-memory fallback) |
| `lib/firebase.js` | Firebase init, Firestore store and FCM push adapters |
| `lib/config.js` | Env flags, read on every call |
| `test/` | `node:test` suites (`npm test`); no Firestore needed |

## Endpoints

All POST bodies are JSON. Responses are JSON. The app treats any non-200 as a
soft failure.

| Method | Path | Body | Success |
|---|---|---|---|
| POST | `/api/register-device` | `{fcmToken, platform, appVersion}` (+ legacy `nostrPubkey`) | `{success: true}` |
| POST | `/api/unregister-device` | `{fcmToken}` | `{success: true}` |
| POST | `/api/webhook/payment` | `{nostrPubkey, amountSats, amountNaira, isIncoming, ...}` | `{success, sent, failed}` |
| POST | `/api/webhook/payment-failed` | `{nostrPubkey, amountSats, ...}` | `{success, sent, failed}` |
| GET | `/api/health` | – | `{status: 'ok', version: '1.1.0', service, requireNip98}` |

Validation: `fcmToken` is a string of 20–4096 chars; `platform` is
`android` / `ios` / `unknown` (default `unknown`); pubkeys are 64 lowercase
hex chars; `amountSats` is a positive integer ≤ 2.1e15.

Errors: `400 {error}` bad input, `401 {error: 'invalid_auth', reason}` bad
signature, `401 {error: 'auth_required'}` missing signature when required,
`403 {error}` not allowed, `429 {error: 'rate_limited'}`,
`500 {error: 'internal_error'}` (details are only logged server-side).

`OPTIONS` returns `204` with no CORS headers; the native app does not need CORS.

If the `FIREBASE_*` env vars are missing, auth checks still run, then
register/unregister return `200 {success: true, message: 'Firebase not configured'}`
and the webhooks return `200 {success: false, sent: 0, failed: 0, ...}`.

## Authentication (NIP-98)

```
Authorization: Nostr <base64(JSON of a signed kind-27235 event)>
```

The event must have:

- `kind` 27235 and a valid `id` and `sig`;
- `created_at` within 60 seconds of server time;
- tag `["u", "<full request URL>"]` — compared after lowercasing scheme and
  host and dropping a trailing slash; the query string must match. The URL
  `PUBLIC_BASE_URL + path + query` is also accepted;
- tag `["method", "POST"]` (case-insensitive);
- tag `["payload", "<lowercase hex sha256 of the exact request body bytes>"]`
  whenever the body is non-empty.

Each event id is accepted once (best-effort, per-instance replay cache).
Headers over 8 KB are rejected.

The **signer's pubkey is the caller's identity**:

- `register-device` links the token to the signer (body `nostrPubkey` is
  ignored) and marks the pubkey as signed (`signedAt`). A signed call may move
  a token from any previous owner; the old owner loses the token.
- `unregister-device` only removes a token owned by the signer (`403` otherwise;
  unknown token is a `200` no-op).
- `webhook/payment*` are self-notifications: the signer must equal body
  `nostrPubkey` (`403` otherwise). The text contains only server-formatted
  numbers, never client text:
  - incoming: `⚡ Payment Received!` / `You received 1,500 sats (₦2,500.50)`
    (naira only if `amountNaira` parses as a number)
  - outgoing: `💸 Payment Sent!` / `You sent 1,500 sats`
  - failed: `❌ Payment Failed` / `A payment of 1,500 sats failed`
  - data: `{type: 'payment' | 'payment-failed', amountSats, isIncoming}`

**A present `Authorization` header must verify.** A bad header is always a
`401`; it never falls back to the unsigned path.

## Grace mode (`REQUIRE_NIP98` unset or `false`)

Shipped app versions (≤ 1.0.8) do not sign, so for one release unsigned calls
are still accepted, with limits:

| Endpoint | Unsigned behaviour |
|---|---|
| `register-device` | Uses body `nostrPubkey`. Rate limit 60/hour per IP and 10/hour per pubkey. `403 signed_registration_exists` if that pubkey has ever registered with a signature. `403 token_owned` if the token belongs to another pubkey via a signed registration. |
| `unregister-device` | Rate limit 60/hour per IP. Removes the token from the owner recorded in `devices/{fcmToken}` (body `nostrPubkey` ignored). `403 signature_required` if the token was registered with a signature. |
| `webhook/payment*` | Rate limit 120/hour per IP (shared by both webhooks; loose because of carrier NAT) and 10/hour per target pubkey. `403 signature_required` if the target pubkey has registered with a signature (upgraded apps sign their webhooks). Otherwise sends only a fixed notification: `Sabi Wallet` / `You have a new wallet update. Open Sabi to see it.`, data `{type: 'payment_update'}`. |

Every unsigned call logs a warning line, e.g.
`{"event":"unsigned_call","route":"register-device","ip_hash":"…","pubkey_prefix":"ab12cd34"}`
(IPs are hashed; only the first 8 chars of a pubkey are logged; FCM tokens are
never logged). Use these to see when old clients have gone.

### When `REQUIRE_NIP98=true`

Every POST without an `Authorization` header gets `401 {error: 'auth_required'}`.
The grace-mode paths above, including the generic notification, stop being
reachable. `/api/health` reports `requireNip98: true`.

## Environment

| Variable | Required | Meaning |
|---|---|---|
| `FIREBASE_PROJECT_ID` | yes* | Service-account project id |
| `FIREBASE_CLIENT_EMAIL` | yes* | Service-account client email |
| `FIREBASE_PRIVATE_KEY` | yes* | Service-account private key (`\n` escaped) |
| `REQUIRE_NIP98` | no | `true` = signatures required; anything else = grace mode |
| `PUBLIC_BASE_URL` | no | Public origin the app signs against, e.g. `https://vercel-api-one-sigma.vercel.app` (no `/api`) |

\* Without them the API runs but cannot store tokens or send pushes.
See `.env.example`; never commit real values.

## Firestore

```
devices/{fcmToken}           {fcmToken, nostrPubkey, platform, appVersion,
                              auth: 'nip98' | 'unsigned', createdAt, updatedAt}
pubkey_devices/{nostrPubkey} {tokens: string[], signedAt?, updatedAt}
rate_limits/{sha256(key)}    {count, windowStart, expiresAt}
```

Configure a Firestore TTL policy on `rate_limits.expiresAt` so old counters
are deleted. When Firestore is unavailable the limiter falls back to
per-instance memory.

## Removed endpoints

These were public, unauthenticated and had no callers in the app; they now
return 404: `/api/debug`, `/api/test-notification`, `/api/webhook/dm`,
`/api/webhook/zap`, `/api/webhook/p2p`, `/api/webhook/vtu`.
`/api/webhook/wake-device` never existed and is still absent.

## Development

```bash
npm install
npm test
```
