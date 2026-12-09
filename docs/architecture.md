# Sabi Wallet architecture

This page describes how the pieces of Sabi Wallet fit together: the Flutter
app, the Breez SDK, Nostr, bill payments and the push-notification backends.
It reflects the code on `main`. Anything we could not confirm is marked
**Unverified**. For how keys and custody work, see
[non-custodial.md](non-custodial.md). For build steps, see
[SETUP.md](../SETUP.md).

## Overview

```mermaid
flowchart TD
    App["Sabi app (Flutter, lib/)"]
    App --> SDK["Breez SDK Spark (Rust, via flutter_rust_bridge)"] --> Spark["Spark operators and SSP"]
    App --> Nostr["Nostr relays (+ nostr.build)"]
    App --> VTU["VTU.ng API (bill payments)"]
    App --> Rates["Currency API (cdn.jsdelivr.net)"]
    App --> Push["Push API (vercel-api/)"] --> FB["Firestore + FCM"] --> Dev["Your device (push)"]
    App -.->|Breez API key, fallback| CF["Cloudflare Worker"]
    App -.->|appears unused| Rust["Rust backend api.sabi.money (separate repo)"]
```

Dotted lines are optional or inactive paths: the Cloudflare Worker is only
used when no local key or `--dart-define` is set.

## Components

| Folder | What it does |
|---|---|
| `lib/` | The Flutter app: UI, state (Riverpod), wallet logic, Nostr, bill payments |
| `lib/services/breez_spark_service.dart` | Wraps the Breez SDK Spark: connect, send, receive, deposits, Lightning address |
| `lib/features/` | Screens and providers per feature (onboarding, wallet, vtu, nostr, profile, ...) |
| `lib/core/services/` | Secure storage, PIN lockout, recovery-phrase screen security, API client, connectivity |
| `lib/config/` | Build config, feature flags, and the gitignored local config files |
| `vercel-api/` | Node.js serverless push-notification API (Vercel), using `firebase-admin` |
| `firebase/` | Firebase project config, Firestore rules and Cloud Functions (`firebase/functions/`) |
| `android/`, `ios/` | Platform projects |
| `scripts/` | Release script (`scripts/release.sh`) |
| `.cargo/config.toml` | Linker flags for 16 KB page sizes. The only Rust in the app is the Breez SDK, bridged with `flutter_rust_bridge` / cargokit |

## Breez Spark integration

- The SDK is `breez_sdk_spark_flutter`, pinned to commit `b9652a54` (v0.29.0)
  in `pubspec.yaml`. It is written in Rust and reaches Flutter through
  `flutter_rust_bridge` and cargokit.
- `connect()` receives the recovery phrase as the seed and a storage folder
  (`<app documents>/breez_spark`). The app uses the SDK's default Spark
  config, so the SDK picks the operators and Spark Service Provider (SSP)
  (`lib/services/breez_spark_service.dart`).
- **Receive:** Lightning invoices, a Lightning address
  (`username@sabiwallet.xyz`, `lib/core/constants/lightning_address.dart`) and
  a static on-chain deposit address. Deposits are claimed by the SDK, by the
  app's auto-claim manager
  (`lib/features/wallet/presentation/providers/auto_claim_manager.dart`), or
  by hand on the Unclaimed deposits screen
  (`lib/features/wallet/presentation/screens/unclaimed_deposits_screen.dart`).
- **Recovery:** the Recover Funds screen supports cooperative recovery only
  (`lib/features/wallet/presentation/screens/recover_funds_screen.dart`).
- **Stable Balance:** optional conversion to the USDB Spark token through the
  SDK's stable-balance config.
- **Breez API key:** `lib/config/breez_config.dart` tries, in order, the local
  override file, `--dart-define=BREEZ_API_KEY`, and then a Cloudflare Worker
  (`https://sabi-breez-config.sabibwalet.workers.dev`). A fetched key is cached
  in secure storage. The worker's source is not in this repo, and it did not
  complete a TLS handshake when checked from a Linux machine on 8 Dec 2026.

## Nostr

- Each user has a Nostr key pair generated on the device, separate from the
  wallet recovery phrase (`lib/features/nostr/services/nostr_service.dart`).
- There are two Nostr code layers (issue #70 notes this duplication):
  - `lib/features/nostr/services/nostr_service.dart`, used by `main.dart`,
    the profile screens and onboarding;
  - `lib/services/nostr/` (`nostr_service.dart`, `relay_pool_manager.dart`,
    `zap_service.dart`, `nostr_profile_service.dart`, `feed_aggregator.dart`,
    `nostr_event_signer.dart`).
- The NIP-99 marketplace (issue #71) lives in `lib/features/trade/`
  (`domain/marketplace_listing.dart`, `data/marketplace_service.dart`) and is
  built on `lib/services/nostr/` (relay pool, profile service for signing,
  event cache). It reads and writes a small curated relay set.
- The app connects to public relays such as `relay.damus.io`,
  `relay.primal.net`, `relay.nostr.band` and `nostr.wine`.
- Profile images are uploaded to nostr.build.
- **Zaps:** `zap_service.dart` resolves the recipient's LNURL and pays the
  invoice through the Breez SDK.
- **Direct messages** use NIP-04-style encryption (kind 4).

## VTU (bill payments)

Airtime, data, electricity and cable TV
(`lib/features/vtu/services/vtu_service.dart`,
`lib/features/vtu/services/vtu_api_service.dart`, `lib/config/vtu_config.dart`):

1. The app converts the naira price to sats using `RateService`
   (`lib/services/rate_service.dart`, which reads the public currency API on
   cdn.jsdelivr.net) plus a markup percentage (`VtuConfig.markupPercentage`).
2. The app calls the VTU.ng API (`https://vtu.ng/wp-json`) directly. It logs
   in with a JWT using an email and password from the gitignored
   `lib/config/vtu_config.local.dart`. Those credentials are compiled into
   the build.
3. "Delivery first": the app asks VTU.ng to deliver the purchase, paid from
   the VTU.ng account balance.
4. Only if delivery succeeds, the app pays the agent's Lightning address (also
   from the local config) in sats through the Breez SDK.
5. If that payment fails after delivery, it is queued in `PaymentRetryService`
   (`lib/services/payment_retry_service.dart`) and retried in the background.
   The order shows "Delivery successful — settlement pending".

The user relies on VTU.ng and the agent to deliver the purchase. That part of
the flow is a service relationship, not something enforced by Bitcoin keys.

## Push notifications

The app registers its FCM token with the push API and, while it is running,
forwards payment events to it. `lib/services/firebase/webhook_bridge_services.dart`
listens to the SDK payment stream in the app and then POSTs to the API. Its
own comment says this covers the foreground case, and that true offline
notifications would need Breez to send webhooks directly.

### vercel-api (in use)

Node.js serverless functions on Vercel, using `firebase-admin` and
`nostr-tools`. The app's default base URL is
`https://vercel-api-one-sigma.vercel.app/api` (overridable). Full contract:
[vercel-api/README.md](../vercel-api/README.md).

| Method | Path | What it does |
|---|---|---|
| POST | `/register-device` | Link an FCM token to the caller's Nostr pubkey (Firestore `devices`, `pubkey_devices`) |
| POST | `/unregister-device` | Remove that link (owner only) |
| POST | `/webhook/payment` | Self-notification: push to the caller's own devices |
| POST | `/webhook/payment-failed` | Same, for failed payments |
| GET | `/health` | Health check; reports `requireNip98` |

POST requests are authenticated with NIP-98 (`Authorization: Nostr <base64
kind-27235 event>`, tags `u`, `method`, `payload`); the signer's pubkey is
the identity. Push text only contains numbers formatted by the server.
Because app versions up to 1.0.8 do not sign, unsigned calls are accepted in
a rate-limited **grace mode** (webhooks then send only a fixed generic
notification) until `REQUIRE_NIP98=true` is set on Vercel.

Removed for security (public, unauthenticated, no callers): `/debug`,
`/test-notification`, `/webhook/dm`, `/webhook/zap`, `/webhook/vtu`,
`/webhook/p2p`.

The app's background sync also calls `POST /webhook/wake-device`
(`lib/services/background_payment_sync_service.dart`). That endpoint does not
exist in `vercel-api/` or `firebase/functions/` (404, treated by the app as a
soft failure).

### firebase/functions

`firebase/functions/src/index.ts` (Firebase project `sabi-wallet`) now only
defines `cleanupStaleTokens` (daily schedule) and `healthCheck`. Its HTTP push
endpoints (`registerDevice`, `unregisterDevice`, `breezPaymentWebhook`,
`p2pTradeWebhook`, `zapWebhook`, `dmWebhook`, `vtuWebhook`,
`sendTestNotification`) were removed for security; the app never called
them. The Firestore rules (`firebase/firestore.rules`) deny all client access.
Whether old versions are still deployed is **Unverified**.

## Rust backend status

There is no Rust backend source in this repo. All of the following **appears
unused / Unverified**:

- The issue template (`.github/ISSUE_TEMPLATE/config.yml`) links a separate
  repo, [sabiwallet/sabi-wallet-backend](https://github.com/sabiwallet/sabi-wallet-backend),
  for "USSD, webhooks and other backend issues". It returned 404 when checked
  on 8 Dec 2026 (private or moved).
- `lib/core/constants/api_config.dart` labels `https://api.sabi.money` as the
  "Rust backend (Nodeless Spark)", but sets `isDev = true`, so the API client's
  base URL is `http://localhost:3000` in this build. It defines
  `/api/v1/wallets/create`, `/api/v1/wallets/{userId}`, `/api/v1/rates` and
  `/api/v1/health/breez`. Nothing in `lib/` saves a backend user id, and
  `createWallet` is only called from tests, so this path appears inactive.
- Separately, the connectivity check pings `https://api.sabi.money/health/breez`
  every 30 seconds (`lib/services/connectivity_service_provider.dart`). The
  "server unavailable" banner is commented out; only timeout and error
  banners show.
- `api.sabi.money` did not complete a TLS handshake when checked from a Linux
  machine on 8 Dec 2026.

## Config and secrets

Private config files are gitignored. Each has a committed `.example` template
with placeholders, so the app builds without real keys:

| Template | Used for |
|---|---|
| `lib/config/breez_api_key.local.dart.example` | Breez API key |
| `lib/config/vtu_config.local.dart.example` | VTU.ng credentials, agent Lightning address |
| `lib/firebase_options.dart.example` | Firebase client config |
| `android/app/google-services.json.example` | Firebase Android config |
| `ios/Runner/GoogleService-Info.plist.example` | Firebase iOS config |
| `android/key.properties.example` | Release signing |
| `config/firebase-service-account.local.json.example` | Admin credentials for server-side scripts |
| `vercel-api/.env.example` | Push API environment |

See [SETUP.md](../SETUP.md) step 3 for the copy commands.

## Known gaps and uncertainties

- Two duplicated Nostr layers (issue #70).
- vercel-api accepts unsigned calls (grace mode) until `REQUIRE_NIP98=true`
  is set; the app must ship NIP-98 signing first.
- The app calls `/webhook/wake-device`, which no backend in this repo defines.
- Push notifications for payments only work while the app is running
  (foreground bridge).
- `firebase/functions` may or may not still be deployed: Unverified.
- The Rust backend (`api.sabi.money`) appears unused and was unreachable:
  Unverified.
- The Cloudflare Worker that serves the Breez API key is not in this repo and
  was unreachable when checked from a Linux machine on 8 Dec 2026.
- VTU.ng credentials are compiled into the app build.
- The operator of the LNURL server for `sabiwallet.xyz` and the issuer of USDB
  are Unverified (see [non-custodial.md](non-custodial.md)).
