# Sako: sealing and locking decision (week 2)

Status: **decided for v1, recommendation for week 4** · Written 15 Dec 2026 for
the Sako week 2 work (`packages/sako` 0.1) · Spec: `docs/SAKO_SPEC.md`
(sections 6 and 7, decision D2)

Labels as in the spec. **(measured)**: printed by `packages/sako/tool/measure.dart`
from tokens actually encoded. **(computed)**: arithmetic on a stated byte
layout; nothing was encrypted or locked. **(unverified)**: needs a real test.
Nothing in week 2 implements locking or encryption.

---

## 1. Decision

1. **v1 sends plain bearer tokens**, with strong warnings and small limits.
   This is the owner's decision of 15 Dec 2026 (spec D2, section 13 q3). Sako
   0.1 has no sealing code. Payload type 3 ("sealed") is reserved and
   rejected. The per-user cap is still the owner's number (D7). Sako knows
   nothing about amounts and sets no cap.
2. **Week 4 candidate (recommended): P2PK-lock the token to the receiver's
   public key**, taken from the receiver's own NUT-18 payment request (the
   `k` tag of the proposed `sms` transport, spec section 7). Add a **compact
   P2PK form** to the codec so locking costs about 45 characters per message
   instead of 128 characters per proof.
3. **Not recommended: the passphrase-sealed envelope.** It is the same size as
   locking but much weaker in practice (section 4.2). Keep it out of the plan
   unless a user need appears that locking cannot meet.
4. **Optional, later: key-based sealing** (encrypting the payload to the same
   receiver key), only to hide amount and mint from the carrier, and only after
   a crypto review. If done, prefer a lean AEAD envelope over NIP-44 v2, which
   costs 1 to 2 extra SMS more (section 3).

## 2. Threat model

SMS is **plaintext to the carrier**. Sako cannot change that: a Sako frame is
base64, an encoding, not encryption. Anyone who sees the text can decode it
with this package.

Who can read a Sako SMS:

| Reader | Plain token (v1) | P2PK-locked | Sealed (key or passphrase) |
|---|---|---|---|
| Mobile carrier, SMS hub, interconnect, lawful intercept | can **spend** it if faster than the receiver | sees amount and mint, **cannot spend** | sees size only, cannot spend (unless passphrase guessed) |
| Anyone with the sender's or receiver's unlocked phone, or its SMS store or backups **(unverified which backups)** | can spend | cannot spend | cannot spend without the key or passphrase |
| Apps holding SMS-read permission (default SMS app, sideloaded malware) | can spend | cannot spend | cannot spend without the key or passphrase |
| SIM-swap attacker or new holder of a recycled number | receives it and can spend | receives it, **cannot spend** (key is in the receiver's wallet, not the SIM) | cannot decrypt (key based) / can if passphrase leaked |
| The receiver's wallet | claims it | claims it with its key | decrypts, then claims |

Always visible, whatever we do: who texted whom, when, and how many
segments (metadata); for plain and locked tokens also the **mint URL and
amount** (inside the payload).

Not solved by any option here:

- **The sender** can double-spend proofs they handed over until the receiver
  claims them (spec 6.1 item 6). Locking does not stop the sender. Only the
  receiver claiming online does.
- **Mint custody**: the mint can still fail or refuse.
- **Spoofed sender numbers**: the receiver's wallet still shows "not verified".

A bearer token is a race: first to swap at the mint wins. v1 mitigations
(already in the spec): small amounts, auto-claim when online, the sender's
"pending / claimed" status with **revoke if unclaimed**, allow-listed mints
only, and the warning copy in spec 5.1.

## 3. Size cost

Base: the test-mint-shaped tokens whose `cashuB` lengths equal the **real**
test-mint tokens of spec Appendix A, DLEQ stripped, Sako compact form, one
message (`SAKO1.<payload>.<fcs>`). 1 SMS = 160 characters, then parts of 153.

| Proofs | Plain v1 **(measured)** | P2PK, raw today **(measured)** | P2PK, compact form **(computed)** | Passphrase envelope **(computed)** | NIP-44 v2 sealed **(computed)** | Lean AEAD sealed **(computed)** |
|---:|---:|---:|---:|---:|---:|---:|
| 1 | 153 ch / **1 SMS** | 377 / 3 | 198 / 2 | 197 / 2 | 362 / 3 | 218 / 2 |
| 2 | 241 / 2 | 656 / 5 | 286 / 2 | 285 / 2 | 490 / 4 | 306 / 2 |
| 3 | 329 / 3 | 934 / 7 | 374 / 3 | 373 / 3 | 576 / 4 | 394 / 3 |
| 6 | 593 / 4 | 1772 / 12 | 638 / 5 | 637 / 5 | 1002 / 7 | 658 / 5 |
| 8 | 769 / 6 | 2332 / 16 | 814 / 6 | 813 / 6 | 1173 / 8 | 834 / 6 |

How each column was obtained:

- **P2PK, raw today (measured).** CDK 0.18.7 built P2PK secrets
  (`SpendingConditions::new_p2pk(key, None)`, no tags) for synthetic proofs
  and encoded the token. The secret becomes a 161-character JSON string
  `["P2PK",{"nonce":<64 hex>,"data":<66 hex>}]` instead of 64 hex
  characters, so the `cashuB` string grows by 128 characters **per proof**
  (366 vs 238 for 1 proof, 2322 vs 1298 for 8). The compact form refuses
  non-hex secrets, so Sako sends these through the raw fallback (type 1,
  carrying the CBOR bytes).
- **P2PK, compact form (computed, not implemented).** Every proof in a locked
  token carries the same lock key; only the nonce differs. A compact P2PK
  flag could store the 33-byte key **once** plus one byte for tags, and each
  proof's 32-byte nonce in place of the 32-byte secret: **+34 bytes per token**
  (about +45 characters), whatever the proof count. It only applies when the
  secret JSON can be rebuilt exactly (same key order, no or known tags);
  anything else stays raw, as today. A refund key and locktime (so the sender
  can recover an unclaimed locked token) would add roughly 40 bytes once, not
  per proof **(computed, assuming tags are stored once; tag layout not
  designed yet)**.
- **Passphrase envelope (computed).** 1 KDF-parameter byte + 16-byte random
  salt + ciphertext (inner payload minus its own header and CRC) + 16-byte AEAD
  tag (nonce derived from the KDF output) + Sako header and CRC: **+33 bytes**.
- **NIP-44 v2 (computed)** from the NIP-44 text re-read on 15 Dec 2026:
  version (1) + nonce (32) + MAC (32), 2-byte length prefix, padding by
  `calc_padded_len` (minimum 32, then 32-byte chunks up to 256, larger chunks
  after). The plaintext **must be UTF-8**, so the binary Sako payload has to
  go in as base64 (4/3). NIP-44 does not carry the sender's key (it comes from
  a Nostr event), so a 32-byte ephemeral key is added. Result: about
  **+200 characters** for 1 proof and +400 for 8, i.e. 1 to 2 extra SMS more
  than the lean options.
- **Lean AEAD (computed).** Ephemeral compressed key (33) + 16-byte tag; the
  nonce is derived from the ECDH secret and not sent: **+49 bytes**.

Reading the table: **compact P2PK costs the same as a passphrase envelope**,
about +45 characters. That is +1 SMS for a 1- or 6-proof token and nothing
for 2, 3 or 8 proofs. Locked tokens through today's raw path are 2.5 to 3
times the plain size, which is why the compact P2PK form belongs in the same
week as locking.

## 4. Options compared

### 4.1 P2PK lock to the receiver's key (recommended for week 4)

- **Protects** against every reader in section 2 except the sender: an
  intercepted locked token cannot be spent without the receiver's private
  key, which never travels and is not on the SIM.
- **Where the key comes from:** the receiver's NUT-18 payment request (spec
  5.3 and 7). Without a request the sender has only a phone number, and a
  phone number is not a key (D2). So the flow is "receiver asks first", and
  plain v1 stays for "sender only has a number".
- **Cashu-native:** the mint enforces it (NUT-11 on today's keysets). No new
  cryptography in Sako; the wallet (CDK) builds and redeems the lock.
- **Open points (unverified here):**
  - Do the allow-listed mints advertise NUT-11? This was not checked in week 2;
    check `GET /v1/info` per mint.
  - NUT-11 moved to `legacy/` on the NUTs main branch as the spec moves to v3
    keysets, where locking goes through NUT-10/`nutroot`/NUT-28 (spec section
    2, "NUT-18 drift"). Pin the NUT commit and support what mints run then.
  - Which key the receiver uses (ecash-seed derived, needs the seed-derivation
    review that `docs/CASHU_PLAN.md` already requires).
  - Refund and locktime policy, so a sender can recover an unclaimed locked
    token. Without it, "revoke if unclaimed" (spec 5.1) does not work for
    locked tokens.
- **Leaks:** amount and mint URL stay readable to the carrier.

### 4.2 Passphrase-sealed envelope (not recommended)

- Needs a secret shared **out of band**. In practice people will text it,
  often on the same channel, which defeats it.
- The carrier keeps the ciphertext and can guess offline at leisure, with a
  money incentive. Short human passphrases fall to that. A memory-hard KDF
  (Argon2id or scrypt) slows guessing but is heavy on the low-end phones Sako
  targets, and adds a dependency and a parameter choice to get right.
- The size is the same as compact P2PK (section 3), but it protects less: a
  guessed or leaked passphrase gives a spendable bearer token, while a leaked
  P2PK message gives nothing.
- What it would add over locking: it hides the amount and mint and works
  without a payment request. The spec already lists it as "idea, not planned"
  (6.2). Keep it there.

### 4.3 Key-based sealing (optional, later)

Uses the same receiver key as P2PK and adds only privacy of amount and mint
from the carrier. After decryption it is still a bearer token unless also
locked. If it is ever wanted, the lean AEAD layout costs about 20 characters
more than compact P2PK. NIP-44 v2 costs 1 to 2 extra SMS more than the lean
options, because of the UTF-8 plaintext rule and padding. Either needs a crypto
review before shipping.

## 5. Consequences for the code

- `packages/sako` 0.1: plain tokens only, DLEQ stripped by default, payload
  type 3 reserved. P2PK tokens already **round-trip exactly** through the raw
  fallback, so a wallet that locks today can still send them, at the sizes
  above.
- Week 4: a compact P2PK flag in payload type 0 (exact-or-raw rule
  unchanged), the NUT-18 `sms` transport model with the `k` tag, and a
  prototype lock/claim against the test mint. Measure real locked tokens
  from the test mint before committing to the layout.
- The app (week 5) shows the segment count from `SakoMessage.segmentCount`
  and keeps the v1 warnings even after locking ships: locking does not hide
  the amount and does not stop the sender.

## 6. Week 4 results: P2PK lock prototype (15 Dec 2026)

What was built (Rust crate `rust/sabi_cashu`, not yet in the Dart app):

- `SabiCashu::send_token_locked(amount, receiver_pubkey_hex)` makes a token P2PK-locked (NUT-11) to the receiver's key, and `receive_token_with_key(token, secret_key_hex)` claims one with the signing key.
- Both are covered by `p2pk_locked_token_needs_the_receivers_key` in `tests/in_process_mint.rs` (a real CDK mint in the test process, fake Lightning backend). It proves: a wallet **without** the key cannot redeem the locked token (balance stays 0), a wallet with the **wrong** key cannot, the holder of the right key can (100 of 100 sats, no fee on that mint), and the same token cannot be claimed twice.
- **Not exposed to Dart.** That needs a flutter_rust_bridge regeneration, which was not done this week: it touches generated files across the app and was out of proportion for a prototype. So the send controller has no "lock to receiver" option yet. This is the gap to close if Auwal wants locking in the beta.
- **NUT-18 request parser** (`SakoPaymentRequest` in packages/sako) reads `creqA...`: id, amount, unit, mints, description, transports (including a draft `sms` one) and the NUT-10 P2PK key (`p2pkPubkey`, only for a plain compressed key).

Measured (lengths only, from the in-process mint, 100 sat, one run): the plain `cashuB` token with DLEQ was **958** characters and the P2PK-locked one **1346**, about 40 percent longer. These come from a keyset with the long (version 01) id, so they are larger than the test-mint numbers in Appendix A; treat them as the relative cost, not the absolute. With DLEQ stripped and the compact encoding the cost is lower; a compact lock layout was **not built**.

NUT-11 support was read from `GET /v1/info` on 15 Dec 2026 for Minibits, Kashu, cashu.chat and the test mint: all four advertise NUT-10, NUT-11 and NUT-12 as supported. Advertised support is not proof that locked swaps work on each mint; only the in-process CDK mint was exercised.

### Open question for Auwal: where does the receiver's lock key live?

A locked token needs a key pair on the **receiving** phone, and the request that carries the public key. Options, none decided:

1. A separate Cashu P2PK key derived from (or stored beside) the ecash seed, so recovering the ecash words recovers the key. Cleanest, but needs a derivation path decided and reviewed.
2. The user's Nostr key (Sabi already has one). Reuses an identity, but ties ecash to a key used for other things.
3. A fresh key per payment request, kept until the token arrives. Best privacy, but a lost phone or reinstall loses unclaimed locked tokens.

Until this is decided, locking stays a prototype and v1 sends plain tokens with warnings and small limits, as decided.

## 7. Receiver lock in the beta app (16 Dec 2026)

Auwal approved the lock on 16 Dec 2026. This brings what section 4 of
docs/SAKO_NUT_DRAFT.md specifies into the app, behind `SABI_SAKO_BETA` only.
Public builds are unchanged.

What ships in the beta:

- `EcashWallet.sendTokenLocked` is now bridged to Dart (flutter_rust_bridge
  regenerated, codegen 2.13.0). It calls the week 4 `send_token_locked`
  unchanged: NUT-11 P2PK, no refund key, no locktime.
- The Sako send screen has an optional "Payment request" field. The sender
  pastes the receiver's NUT-18 request (`creqA...`):
  - If it carries a NUT-10 `P2PK` key (a plain compressed key), the token
    is locked to that key, and the screen says "Locked to the receiver's
    key". The confirm sheet says there is no refund.
  - If it has no lock key (or no request is given), a plain bearer token is
    sent, as before, and the screen says it is not locked and anyone who
    reads the texts can spend it.
  - If it asks for a lock Sabi cannot make (another NUT-10 kind, or a P2PK
    key that is not a plain compressed key), nothing is sent. Sabi never
    falls back to an unlocked token when a lock was asked for.
  - The request's amount, unit (sats only), mint list and draft `sms`
    transport number are respected; a mismatch is refused before any token
    is made.
- Logic: `SakoLockPlan` (lib/features/sako/domain/sako_lock.dart), used by
  `SakoSendController.createAndPrepare(paymentRequest: ...)`. Tests:
  test/sako/sako_lock_test.dart and the "receiver lock" group in
  test/sako/sako_controllers_test.dart (fake wallet). A real locked send
  through the bridge has not been run on a phone yet.

Still undecided (unchanged from section 6, nothing invented here):

- **Where the receiver's lock key lives.** Sabi does not create a lock key
  or a locked payment request, and cannot redeem a locked token
  (`receive_token_with_key` is still not bridged). So today a Sabi user can
  lock to a request made by another wallet that publishes a P2PK key, but a
  Sabi-to-Sabi locked send is not possible yet. Options 1 to 3 in section 6
  are still open.
- **How the request reaches the sender.** The draft says the request
  carries the key; how it travels (pasted, QR, its own SMS) is not
  specified, so the field is paste-only.
- **Refund and locktime.** None: if the receiver never redeems, the sender
  cannot take the sats back. The sender status screen can still check
  spent or unspent, but "take it back" will fail for a locked token.
- **Compact P2PK form.** Not built; locked tokens go through the raw path
  and are about 40 percent longer (section 6 numbers).
- The 5,000 sat send limit is a separate pull request and is not changed
  here.
