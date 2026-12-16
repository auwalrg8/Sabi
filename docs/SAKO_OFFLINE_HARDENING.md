# Sako offline hardening

Status: draft, test mints only, everything behind `--dart-define=SABI_SAKO_BETA=true`. Nothing here has run on a real phone. Source plan: Project 3 in `/workspace/sabi-plans/three-projects-phase-plans.md`. Phase 5 (field test) is not part of this work.

Ecash is a bearer instrument and SMS is plain text to the carrier. Nothing in this document changes that: anyone who reads a token can try to redeem it first. This work makes the app honest about what it knows, and gives the sender a way to find out whether a token was claimed.

## 1. What week 4 gave us, and what this adds

| Week 4 behaviour | Where it lives | What this work adds |
|---|---|---|
| Pending until online, auto-claim with backoff | `SakoPendingClaimer` | The claim UI never says "received" while the mint has not accepted the token. Saved tokens are shown as "waiting for the mint" (phase 2). |
| Offline DLEQ check (NUT-12) with cached mint keys | `SakoDleqVerifier` (pure Dart, pointycastle) | A typed five-state result, `SakoDleqResult`, in `packages/sako`: valid, invalid, noDleqInToken, mintKeysNotCached, unknownMint. The old three-state verdict is gone; the app uses the new type everywhere (phase 1). |
| DLEQ stripped by default, opt-in to keep it | `SakoOptions.includeDleq` | Unchanged. The size cost stays visible: each proof's DLEQ adds 144 characters in a `cashuB` token, so a 1000 sat token goes from 994 to 1858 characters. |
| P2PK lock prototype (Rust only) | `send_token_locked` | Sending a locked token is now bridged and used by the Sako send screen when the receiver's request has a P2PK key (docs/SAKO_SEALING.md section 7). Redeeming one is not; receiver key management is still Auwal's decision. |
| Plain tokens, strong warning, small limits | Send screen, `SakoLimits` | Unchanged. |
| Nothing remembers a token after it is claimed or dismissed | n/a | A local record of token fingerprints already seen or claimed, so a replayed SMS is flagged (phase 2). |
| Nothing asks the mint whether proofs are spent | n/a | An optional NUT-07 spent-state check on the receiving side (phase 2) and on the sender's side (phase 3). |
| The sender cannot tell if a token was claimed | n/a | A sent-token record, a "claimed or not yet" status, and a reclaim flow (phase 3). |
| `sms:` intent is hard-wired into the send controller | `SmsComposer` | An abstract `SakoSmsGateway` in `packages/sako`, the intent adapter as the default, and optional adapter skeletons (phase 4). |

## 2. Phase 1: DLEQ result model

`classifySakoDleq` in `packages/sako` is pure: it takes the token view, whether the mint is known, a lookup for cached keys and a proof verifier, and returns a `SakoDleqResult`. The crypto (secp256k1, pointycastle) stays in the app so the package keeps zero dependencies.

Order of decisions:

1. No proofs: `noDleqInToken`.
2. Mint not in the wallet's list: `unknownMint` (nothing to check against, and the claim itself will be refused).
3. A proof that has a DLEQ and cached keys but does not verify: `invalid`. This wins over everything that follows, so a tampered proof is never hidden by a missing one.
4. Any proof without a DLEQ: `noDleqInToken`.
5. Any proof whose keyset or amount has no cached key: `mintKeysNotCached`.
6. Otherwise `valid`.

What each state means for the user:

- **valid**: the mint signed these proofs (checked offline). It does not prove they are unspent.
- **invalid**: do not claim. The app refuses to claim and says so.
- **noDleqInToken**, **mintKeysNotCached**, **unknownMint**: nothing was proven either way. This is not a sign of fraud, and the claim goes ahead as before (or is refused if the mint is unknown).

Tests: `packages/sako/test/dleq_result_test.dart` covers every state and the precedence with synthetic proofs. `test/sako/sako_dleq_test.dart` covers the real crypto against CDK 0.18.7 vectors, including a tampered `e`, `s`, `r`, secret and amount, a wrong key, a partly stripped token, an unknown mint and an uncached keyset.

## 3. Phase 2: double-spend warnings

Goal: warn when the same ecash text shows up again, and let the receiver ask the mint, without ever saying "received" before the mint has accepted it.

**Seen and claimed record.** `SakoSeenTokens` keeps one entry per token, keyed by `SHA-256("sako-seen-v1:" + secret)` of each proof secret. Only these hashes are stored (SharedPreferences key `sako_seen_v1`); the secrets and the token text are not. An entry is "seen" when the token is shown on the receive screen and "claimed" once the mint accepted it on this phone. The record holds at most 2000 entries and drops the oldest first. Limits, stated plainly: it is local to this phone and this install (a reinstall or a second phone starts empty), and a hash match only says "this phone has seen these secrets", not that anyone else did.

**Online check (NUT-07).** `POST {mint}/v1/checkstate` with `{"Ys":[...]}`, where Y is hash_to_curve(secret) as compressed hex. Only the Ys leave the phone, never the secrets, and a Y alone cannot be spent. The answer maps to `SakoSpendState` (unspent, spent, pending, unknown); a missing, odd or failed answer is `unknown`, never "unspent". CDK 0.18.7 has `Wallet::check_proofs_spent`, but the Sabi `rust/sabi_cashu` crate and its flutter_rust_bridge API do not expose it, and regenerating the bridge was kept out of this change. So the check is pure Dart over HTTPS (`HttpSakoSpendCheck`, 8 second timeout). It runs only when the receiver taps "Check with the mint"; nothing is sent automatically.

**Claim screen states** (`SABI_SAKO_BETA` only):

| Situation | What the screen says |
|---|---|
| DLEQ valid | Checked offline (and "Nothing is yours until the mint accepts it") |
| DLEQ invalid | Check failed, claim is blocked |
| No DLEQ in the text | No signature proof, could not be checked offline |
| Keys not saved | Go online once with this mint |
| Mint not in the list | Not checked, mint is not in your list |
| Seen before | A warning that this phone has seen this ecash before |
| Claimed before | "You already claimed this ecash on this phone." |
| Mint says unspent / spent / pending / unknown | The mint's answer in plain words |

Wording rules, enforced by `test/sako/sako_wording_test.dart`: no em dashes in any Sako string in any locale, and claim, waiting, spend, replay, DLEQ, status, sent and reclaim strings never say "received" or "you got". "Claimed" appears only for the mint accepting the token, or in an allow-listed set of strings.

## 4. Phase 3: sender status and reclaim

Goal: the sender can see whether the ecash was claimed, and take it back if it was not. Be honest: it is a race. Whoever redeems first at the mint wins.

**Sent record.** When a token is prepared for sending, `SakoSentLedger` stores its Ys, amount, mint and time (up to 50 records, finished ones dropped first). While the token can still be reclaimed, the token text is also kept, in secure storage (key `sabi_sako_sent_v1`), because taking it back means redeeming it. Once it is claimed or reclaimed the token text is deleted and only the status stays.

**Status.** "Check now" asks the mint (NUT-07, Ys only). Spent means claimed; unspent means not claimed yet; pending and unreachable stay "not sure" and never become "unspent". The screen is `Sent by SMS` (`ecash-sako-sent` entry on the ecash beta screen, and a link after a send finishes).

**Take it back.** CDK has `revoke_send(operation_id)` and `get_pending_sends`, but they are not exposed through the Sabi bridge (same reason as above). Instead the sender redeems the same token into their own wallet through the existing `EcashService.redeemToken`, which is a normal swap: the mint turns the old proofs into new ones the sender owns. The ledger checks the mint first, then redeems. Outcomes: reclaimed (balance back), already claimed (mint says spent, or the swap fails with token already spent), failed (network, retry later) and not applicable.

Proven end to end against an in-process mint in `rust/sabi_cashu/tests/in_process_mint.rs`: before the receiver claims, the sender's check says UNSPENT, reclaim restores the balance and the proofs become SPENT so the receiver loses; after the receiver claims, the check says SPENT and reclaim fails with TokenAlreadySpent.

Known gap: CDK's own bookkeeping for the original send (its saga record) is not explicitly closed by the swap approach. Balances are correct in the tests, but a real-mint run should confirm CDK does not show a stale pending send. That needs a build with a test mint on a phone.

## 5. Phase 4: SMS gateway interface

Goal: one small interface for how a Sako text leaves the phone, so a service (a merchant or an NGO paying out) can later send without the person pressing Send, without changing what the app does today.

**In `packages/sako` (pure Dart, no network, no permissions):**

- `SakoSmsGateway`: `id`, `kind` (intent, phoneAsGateway, httpApi), `needsPersonToPressSend`, `isAvailable()`, `send(SakoOutgoingText)`.
- `SakoOutgoingText` (to, body, idempotencyKey). Its `toString` shows lengths only, because the body is a bearer token.
- `SakoSmsSendResult` with `SakoSmsStatus`: handedToSmsApp, accepted, rejected, unavailable, failed. No status means "delivered": SMS delivery is never confirmed here.
- `SakoIntentGateway`: the default. Wraps a callback that opens the SMS app. The app supplies it with `sakoIntentGatewayFor(composer)`, which builds the same `sms:` link as before, so behaviour is unchanged. The send controller now sends through the gateway (`sakoSmsGatewayProvider`).
- `SakoHttpSmsGateway`: an optional skeleton for the phone-as-gateway and paid-API paths. It only talks to an **operator-run server**. It has no field for a provider credential, rejects `http` (except localhost) and URLs with a user or query, and takes an injected `SakoGatewayTransport`. How the app proves itself to the operator server is the host's job and is not designed here.
- `SakoUpstream` labels: gatewayPhone, africasTalking, termii, other. These are labels sent to the operator server. **Provider details are unverified:** Nigeria coverage, price, sender-id rules, terms and rate limits for Africa's Talking and Termii have not been checked, and no account was opened.

**Operator server contract (proposal, not built):**

- `POST {base}/v1/sms`, header `Idempotency-Key`, JSON `{"provider":"termii","to":"+234...","body":"..."}`.
- 200 or 202 with `{"accepted":true,"ref":"..."}`: the server took it ("accepted", not delivered). 400, 401, 403, 422: refused. 408, 429, 5xx: try later.
- `GET {base}/v1/health`: 200 when ready.
- The server holds the provider API key or the gateway phone's access, applies its own limits and logs no message bodies. Delivery receipts are out of scope here.

**Tested against mocks only** (`packages/sako/test/sms_gateway_test.dart`). Not wired into any screen: the app only offers the intent gateway. No SMS permission, no paid account, no credential in the app.

## 6. What stays out

SMS read permissions, any real-money beta before Auwal sets the cap and the Nigeria legal check is done, paying for any gateway, publishing to pub.dev or crates.io, and the phase 5 field test.
