# Sako offline hardening

Status: draft, test mints only, everything behind `--dart-define=SABI_SAKO_BETA=true`. Nothing here has run on a real phone. Source plan: Project 3 in `/workspace/sabi-plans/three-projects-phase-plans.md`. Phase 5 (field test) is not part of this work.

Ecash is a bearer instrument and SMS is plain text to the carrier. Nothing in this document changes that: anyone who reads a token can try to redeem it first. This work makes the app honest about what it knows, and gives the sender a way to find out whether a token was claimed.

## 1. What week 4 gave us, and what this adds

| Week 4 behaviour | Where it lives | What this work adds |
|---|---|---|
| Pending until online, auto-claim with backoff | `SakoPendingClaimer` | The claim UI never says "received" while the mint has not accepted the token. Saved tokens are shown as "waiting for the mint" (phase 2). |
| Offline DLEQ check (NUT-12) with cached mint keys | `SakoDleqVerifier` (pure Dart, pointycastle) | A typed five-state result, `SakoDleqResult`, in `packages/sako`: valid, invalid, noDleqInToken, mintKeysNotCached, unknownMint. The old three-state verdict is gone; the app uses the new type everywhere (phase 1). |
| DLEQ stripped by default, opt-in to keep it | `SakoOptions.includeDleq` | Unchanged. The size cost stays visible: each proof's DLEQ adds 144 characters in a `cashuB` token, so a 1000 sat token goes from 994 to 1858 characters. |
| P2PK lock prototype (Rust only) | `send_token_locked` | Unchanged. Not exposed to Dart; receiver key management is still Auwal's decision. |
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

See the phase 2 section below once built.

## 4. Phase 3: sender status and reclaim

See the phase 3 section below once built.

## 5. Phase 4: SMS gateway interface

See the phase 4 section below once built.

## 6. What stays out

SMS read permissions, any real-money beta before Auwal sets the cap and the Nigeria legal check is done, paying for any gateway, publishing to pub.dev or crates.io, and the phase 5 field test.
