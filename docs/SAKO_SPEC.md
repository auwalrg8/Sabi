# Sako: send Cashu ecash by SMS (design spec, week 1)

Status: **draft for review** · Written 8 Dec 2026 · Owner: Auwal Abubakar · Drafted by the Sabi Wallet product-lead bot
Tracking: Cashu epic [#72](https://github.com/auwalrg8/Sabi/issues/72) · Plan: [8-week pick](https://cursor.com/canvas/store-21955bad-b5e0-4529-9704-4569f4594be8/835c569d-d4fd-47aa-90d2-34285ecbc837)

Everything here is a proposal. Numbers marked **(measured)** came from a script or a live request on 8 Dec 2026. Numbers marked **(estimate)** are judgements, not measurements. **(unverified)** means "needs a test on real phones before anyone relies on it". Nothing in this document has been published, reserved or posted anywhere.

---

## 1. What Sako is, and what it is not

**Sako** is a small open-source protocol and a pure-Dart package for putting [Cashu](https://cashu.space) ecash into a text message, and for reading it back out on the other side. It is meant as a new delivery method (a "transport") for Cashu payment requests ([NUT-18](https://github.com/cashubtc/nuts/blob/main/18.md)), with Sabi Wallet as the first app that uses it.

Sako **is**:

- a compact, SMS-friendly encoding of a Cashu token (`cashuB…`) and of a payment request, with segmentation, reassembly and a checksum;
- a send flow that needs **no SMS permission** (the app pre-fills the phone's own SMS app; the user presses Send);
- a receive flow that needs **no SMS permission** (tap a link, share to the app, or paste);
- a "pending until online" state, so a receiver with no data can be handed a token and claim it later.

Sako is **not**:

- a way to hide payments. SMS is not private (see section 6).
- non-custodial. Ecash is custodial to its mint. Sabi's "non-custodial" claim applies to the Lightning wallet (Breez Spark) only. Never describe ecash as non-custodial or "safe".
- a replacement for Breez. Lightning stays on Breez Spark; Sako adds a rail on top of Cashu.
- the first time anyone has typed a Cashu token into a text message. Cashu tokens are just text, and the Bitcoin Design guide already lists SMS as a way to hand one over by copy and paste. A hobby project ([Seam](https://github.com/thatlinuxguyyouknow/seam)) also lists SMS among its manual channels. What is new here, as far as research on 8 Dec 2026 found, is a **documented, tested, reusable encoding and transport** with a library other wallets can use. Public wording must stay that narrow ("a standard way to send ecash by SMS", never "first").
- a feature-phone solution. A phone that cannot run an app (USSD or basic handsets) is out of scope for v1; a gateway for those would be custodial and is a separate study.

---

## 2. Facts checked on 8 Dec 2026

| Item | Finding | Source |
|---|---|---|
| cdk-dart | Latest stable release **v0.18.7** (8 Dec 2026), tag commit `8ce26db6a2d4011c4cad44ded6f58ed7942acfd8`. Nightlies also exist (`v0.18.0-nightly.20261208…`, pre-release). Not on pub.dev; install as a git dependency. Licence file: MIT per the README (the GitHub API reports none for the repo itself). | [releases](https://github.com/cashubtc/cdk-dart/releases), [README](https://github.com/cashubtc/cdk-dart) |
| cdk-dart requirements | Dart SDK `^3.10.0`; uses Dart native-assets build hooks (`hook/build.dart`). Ships prebuilt native libraries per platform; falls back to building the Rust source with `native_toolchain_rust` if none is present. Prebuilt Android targets: aarch64, armv7, x86_64. iOS: aarch64 device only (prebuilt). | `pubspec.yaml`, `hook/build.dart`, `prebuilt/` in the repo |
| Sabi's toolchain | `pubspec.yaml` has `sdk: ^3.7.2`; CI pins Flutter **3.38.3**. cdk-dart needs Dart 3.10, so the SDK constraint must rise to `^3.10.0`. Flutter 3.38 should ship Dart 3.10 (check with `flutter --version`; **unverified here**, no Flutter on this box). | `pubspec.yaml`, `.github/workflows/ci.yml` |
| cdk-dart API | `Wallet` (constructor takes mint URL, unit, **mnemonic string**, a `WalletStore`, config), with `prepareSend`, `receive`, `mintQuote`, `mint`, `prepareMelt`/`meltQuote`, `checkSendStatus`, `revokeSend`, `verifyTokenDleq`, `checkProofsSpent`, `restore`, `totalBalance`. Also `Token` (`decode`, `encode`, `proofsSimple`, `mintUrl`, `memo`, `value`, `urEncoder` for animated QR), `PaymentRequest` (`fromString`, `toStringEncoded`, `toBech32String`, `transports`), `PaymentRequestPayload`, `TransportType` (**only `nostr` and `httpPost`**), `NostrInbox`. | `lib/src/generated/cdk_ffi.dart` at `main` |
| cdk-dart live tests | The repo's own tests run live-mint cases only when `CDK_DART_TEST_MINT_URL` is set, e.g. `https://testnut.cashudevkit.org`. | `test/wallet_test.dart` |
| Test mint | `https://testnut.cashudevkit.org` answered on 8 Dec 2026: `cdk-mintd/0.18.0`, description "These are not real sats". Active sat keyset `00163d7a87ffcd92` (input fee 100 ppk); an inactive v3-style keyset `01025cf7…` is also listed. | live `GET /v1/info`, `/v1/keysets` |
| cdk-flutter | Archived. Do not use. | [repo](https://github.com/cashubtc/cdk-flutter) |
| NUT-18 | Defines request fields `i a u s m mp sm d t nutroot`, transports `nostr` and `post` (HTTP), and says an **empty transport means the payment is delivered in-band** by whatever channel the app chooses. No SMS transport exists, and no open NUT issue or PR on SMS was found on 8 Dec 2026. | [NUT-18 on main](https://github.com/cashubtc/nuts/blob/main/18.md) |
| NUT-18 drift | The `main` branch of the NUTs repo is mid-transition to **v3 keysets** (BLS signatures, `nutroot` locking, NUT-28 "pay to blinded key"). The legacy specs (NUT-10 P2PK conditions, NUT-11/12/14) moved to `legacy/`. Mints in production today (and the test mint's active keyset) are still pre-v3. The published site [cashubtc.github.io/nuts](https://cashubtc.github.io/nuts/18/) still shows the older `nut10` field. Sako must work with **both** and pin the NUT commit it targets. | NUTs repo, `README.md` |
| Token format | `cashuB` = CBOR, `base64_urlsafe`, URI form `cashu:cashuB…`. Fields: `m` mint, `u` unit, `d` memo, `t[]` of `{i keyset id, p[] proofs {a amount, s secret, c signature, d dleq, si spend-info}}`. A token holds proofs from one mint. `cashuA` (JSON) is deprecated. | [NUT-00](https://github.com/cashubtc/nuts/blob/main/00.md) |
| Other transports in the wild | NUT-16 animated QR (UR format), NUT-26 bech32m request encoding (`creqb1…`, smaller than `creqA…`; uppercase for QR). | NUT-16, NUT-26 |
| Package names | `sako` is **free on pub.dev** (404 on 8 Dec 2026) and **free on crates.io** (API says it does not exist). On npm a package named `sako` exists (v1.0.0, "first package"; unrelated, and irrelevant to a Dart package). `github.com/auwalrg8/sako` is free. A Monero web UI named `CamilleScholtz/sako` exists on GitHub (unrelated). Nothing has been reserved. | pub.dev API, crates.io API, `gh` |
| Prebuilt Android library | The v0.18.7 `aarch64-linux-android` library is **18,442,976 bytes (about 17.6 MiB) uncompressed (measured)** and its ELF `LOAD` segments are aligned to **4 KB (0x1000), not 16 KB (measured with `readelf`)**. See section 8. | `prebuilt/aarch64-linux-android/` |
| Play: SMS permissions | Restricted to default SMS/Phone/Assistant handlers, plus a short exception list that is "subject to Google Play review and approval", only "when there's currently no alternative method". The policy itself lists the **SMS intent** and **Share intent** as alternatives that need no sensitive permission. | [Play policy](https://support.google.com/googleplay/android-developer/answer/10208820) |
| Play: 16 KB pages | Apps targeting Android 15+ must support 16 KB page sizes; from **1 Feb 2027** updates that do not will be blocked. | [Android docs](https://developer.android.com/guide/practices/page-sizes) |

---

## 3. Decisions in this spec (D1, D2 and D8 decided on 15 Dec 2026; the rest open until Auwal approves)

| # | Decision | Why |
|---|---|---|
| D1 | **DECIDED 15 Dec 2026 (section 13 q2).** **No SMS permissions, ever, in the Play build.** Send by pre-filled `sms:` intent; receive by tapping a link, "Share to Sabi", or paste. | Play restricts `READ_SMS`/`RECEIVE_SMS`/`SEND_SMS` and names intents as the alternative. Sabi plans a Play listing. |
| D2 | **DECIDED 15 Dec 2026 (section 13 q3): v1 sends plain tokens with strong warnings and small limits; locked tokens in week 4.** **Plain bearer token is the v1 baseline; encryption is an add-on that needs the receiver's public key.** A phone number is not a key. | The 8-week plan says "encrypted to the receiver", but a sender who only has a phone number has nothing to encrypt to. See 6.2 for how a NUT-18 payment request solves it. |
| D3 | **Compact binary encoding ("Sako payload") plus a raw fallback** that just carries the standard `cashuB` string. The compact form must convert back to a byte-for-byte-valid token, or the encoder falls back to raw. | A standard `cashuB` token with one proof is already over one SMS (222 characters, measured on a synthetic token). Compaction saves roughly a third (section 4.3). |
| D4 | **Pure-Dart package `sako`** with no Flutter and no cdk-dart dependency. Sabi adapts it to cdk-dart. | Other wallets, servers and CLIs can use it; no native build needed to test. |
| D5 | **Start on pre-v3 keysets (what mints serve today) and carry v3 spend-info opaquely.** Never rewrite fields the codec does not understand. | The NUTs are moving; raw fallback keeps unknown tokens intact. |
| D6 | **Whitelisted mints for received tokens.** An unknown mint's token is shown as "worth unknown" and cannot be auto-claimed. | Otherwise "you received 50,000 sats" from a worthless mint is a scam. |
| D7 | **Caps are not set in this spec.** The per-user ecash cap is still Auwal's decision and must not be hard-coded as a guess. Week 1 uses only the test mint. | `docs/CASHU_PLAN.md` and the Notion brief. |
| D8 | **DECIDED 15 Dec 2026 (section 13 q1):** Name: **Sako** (package, repo `auwalrg8/sako`), Hausa `saƙo`, "message". Final. | Confirmed by Auwal. |

---

## 4. SMS facts and the encoding

### 4.1 Limits (standard GSM behaviour)

- One SMS: **160 characters** in the GSM 7-bit alphabet, or **70** if any character falls outside it (the whole message then switches to UCS-2).
- A long text is split into linked segments of **153** (GSM 7-bit) or **67** (UCS-2) characters. The receiving phone usually joins them again before the user sees them. Each segment is a separate SMS on the wire and is normally billed as one.
- Base64url uses `A-Z a-z 0-9 - _`. All of these are in the basic GSM 7-bit set, so a base64url payload stays at 160/153 per segment. Characters such as `{ } [ ] ~ ^ | \` and `€` cost two characters, and any emoji or smart quote forces UCS-2. **Sako must reject or strip memo text that is not GSM-safe**, otherwise the segment count more than doubles without the user noticing.
- Behaviour that **varies by phone, SMS app and carrier and has not been measured here (unverified)**: the maximum number of linked segments that are delivered reliably, whether a long message is silently converted to MMS (which needs mobile data) by the SMS app, delivery delays and reordering. These go into the week 7 field test.
- What a segment costs a Nigerian user is **not researched here**. Do not quote a price anywhere until measured.

### 4.2 Why tokens do not fit in one SMS

Cashu amounts are made of power-of-two proofs, so a token carries at least one proof per set bit in the amount (1000 = 512+256+128+64+32+8, so at least 6 proofs; the worst case below 100,000 is 16 proofs). Each proof carries a 32-byte random secret and a 33-byte signature. That is incompressible, so size grows roughly linearly with proof count.

Measured on **synthetic** tokens (random bytes in the real NUT-00 V4 structure, mint URL `https://mint.example.com`, one keyset, no memo, no DLEQ), computed with a script on 8 Dec 2026. These must be re-measured on real tokens from the test mint in week 1 (acceptance criterion A7); **the real measurements are in Appendix A** (15 Dec 2026):

| Proofs | Standard `cashuB` chars | SMS segments | Sako compact chars (incl. header) | SMS segments | With DLEQ proofs (offline check), chars | SMS segments |
|---:|---:|---:|---:|---:|---:|---:|
| 1 | 222 | 2 | 153 | 1 | 281 | 2 |
| 2 | 368 | 3 | 241 | 2 | 497 | 4 |
| 3 | 513 | 4 | 329 | 3 | 713 | 5 |
| 4 | 658 | 5 | 417 | 3 | 929 | 7 |
| 6 | 950 | 7 | 593 | 4 | 1361 | 9 |
| 8 | 1244 | 9 | 769 | 6 | 1793 | 12 |
| 10 | 1540 | 11 | 945 | 7 | 2225 | 15 |

Reading the table honestly:

- Even compacted, a "normal" payment of 4 to 8 proofs is **3 to 6 SMS segments**. Sako is not "one text per payment".
- **Offline verification (DLEQ proofs) roughly doubles the size.** v1 therefore does **not** include DLEQ by default; the receiver sees "unverified until online". Include it only when the sender chooses "verifiable offline" and accepts the extra segments.
- The sender can shrink a payment by swapping at the mint into larger denominations first, which costs a mint fee and needs data. Optional, later.
- Do not promise a maximum payment size. The app should compute the segment count before sending and show it ("this will be 4 text messages").

### 4.3 The Sako payload (binary, then base64url)

```
byte 0   version(high nibble)=1 | type(low nibble)
           0 = compact token       1 = raw token (UTF-8 of "cashuB...")
           2 = payment request     3 = sealed (encrypted inner payload, add-on, section 6.2)
byte 1   flags: bit0 = has DLEQ, bit1 = has memo
-- type 0 (compact token) --
u8       mint URL length, then mint URL (UTF-8, trailing "/" removed)
u8       unit (0 = sat; anything else -> use raw)
u8       keyset id length (8 or 33), then keyset id bytes
[u8+...] memo length and bytes (GSM-safe only) if flag bit1
varint   proof count
per proof:  u8 log2(amount) | 32 bytes secret | 33 bytes C | [32 e | 32 s | 32 r if DLEQ]
-- all types --
last 4 bytes: first 4 bytes of SHA-256 of everything before them
```

Rules:

- Compact is used **only when it is lossless**: one keyset, unit sat, every amount a power of two, every secret exactly 64 lowercase hex characters, no spend-info (`si`) or other unknown fields. Otherwise the encoder emits type 1 (raw) with the original `cashuB` string, so nothing is ever altered or lost.
- Decoding compact rebuilds a standard V4 token; the wallet (cdk-dart) then decodes and validates it as usual. A property test must prove `decode(encode(token)) == token` (after normalising map order) for thousands of random tokens, and the raw fallback must pass real tokens from cdk-dart untouched.
- Hex secrets are text in CBOR (64 characters). Storing them as 32 bytes is the main saving; the rest is base64's 4/3 overhead. Cashu secrets that are NUT-10 JSON (P2PK, HTLC) are not 64-hex and so go raw.
- The checksum catches mixed-up or damaged parts. It is **not** a signature and gives no security.

### 4.4 Text frames (what is actually typed into the SMS)

```
SAKO1.<id>.<i>.<n>.<chunk>
```

- `id`: 4 base64url characters chosen at random per message (ties parts together).
- `i`/`n`: part number and total parts in decimal. Chunk size is chosen so each frame fits one 153-character GSM segment when sent as separate texts, or the whole thing is one long message (see modes).
- A single long SMS uses `n = 1`.

Two sending modes (the user never has to pick; the app decides and shows the segment count):

- **Mode L (link, preferred when the site is ready):** one message containing a link `https://<new-domain>/s#SAKO1.<payload>.<fcs>` (**domain pending**: `sabiwallet.online` and `sabiwallet.xyz` are not being renewed; the new domain is chosen in January 2027, see `docs/SAKO_APPLINKS_PENDING.md`). The part after `#` is never sent to the web server. If Sabi is installed the Android App Link opens it directly; if not, the page explains how to get a Cashu wallet. Requires `assetlinks.json` on the site (the landing-page repo, currently blocked on repo access) and a test that the SMS app keeps and linkifies a long URL **(unverified)**. Some phones or carriers may warn about links in unknown texts **(unverified)**.
- **Mode T (plain text):** the frame as text, one long message. This always works with paste. If a phone converts it to MMS or truncates it, fall back to **Mode P**.
- **Mode P (parts):** `n` separate texts, each one segment. The app opens the SMS app once per part with the next part ready (the user presses Send each time) and tracks "part 2 of 4 sent". Worst for UX, best for reliability.

The receiver accepts all three, in any order, and shows "2 of 4 parts received" until complete.

---

## 5. UX flows (proposal)

All text below is English draft copy. Hausa and Yoruba strings need native-speaker review before shipping (the app's 44 translated strings each are currently unreviewed).

### 5.1 Send ecash by SMS

1. Ecash screen → **Send** → **By text message (SMS)**.
2. Pick a contact (Sabi already requests contacts permission) or type a number. Numbers are normalised to E.164 (+234…); wrong-looking numbers are rejected.
3. Enter the amount in sats (naira equivalent shown with the existing rate service). The app checks the balance and the allow-listed mint cap.
4. **Review screen** shows: amount, mint name and URL, "This will be N text messages", and the warning card: *"Ecash is like cash. Anyone who sees this text can spend it. The mint holds the bitcoin behind it. Send small amounts, to a number you trust."* The user ticks nothing; they must tap **Open messages**.
5. The app creates the token with cdk-dart (`prepareSend`), encodes it, opens the phone's SMS app with the number and the text pre-filled (`sms:` intent; no permission), and shows **"I pressed send"** / **"Cancel"**.
6. If the user cancels or never confirms, the token's proofs stay reserved and can be **revoked** (cdk-dart `revokeSend`) back into the wallet. The send screen shows "Pending: not yet claimed" and checks the token's state at the mint (`checkSendStatus`); it flips to "Claimed" once the receiver has swapped it.
7. A "Revoke if unclaimed" button is available while pending.

### 5.2 Receive ecash from an SMS

Three entry points, all without SMS permission:

1. **Tap the link** in the SMS app (Mode L). Android opens Sabi on a Claim screen.
2. **Share/Copy**: the user long-presses the text, copies it, and opens Sabi. On resume, if the clipboard holds a Sako frame or a `cashu…` token, Sabi offers "Claim ecash from your clipboard?" (foreground only; Android shows its own clipboard-access notice on recent versions **(unverified which)**).
3. **Paste/Scan** inside the Ecash screen (also covers a token received through any other app).

Claim screen shows: amount, mint name and URL, "from +234… (not verified: anyone can fake a sender)", mint trust state (allow-listed or **unknown mint: cannot confirm this is worth anything**), and the part progress for multi-part messages.

- Online: **Claim** swaps the proofs with the mint (cdk-dart `receive`) and the balance updates.
- Offline: the token is stored as **Pending until online** with a clear badge ("Not yours yet. We will claim it when you have data. The sender could still spend it."). When connectivity returns the app tries to claim automatically (only for allow-listed mints) and notifies.
- If the token is already spent: "This token was already used."
- If only some parts arrived: "Waiting for part 3 of 4."

### 5.3 Receiver asks first (payment request over SMS)

1. Receiver chooses **Request ecash**, enters amount (optional) and a note, and the app builds a NUT-18 request that includes the receiver's phone number and key (section 7).
2. The request is sent to the payer as a text (type 2 payload, same frame format) or shown as QR.
3. The payer's wallet reads it, builds a matching token, and returns it by SMS to the number in the request, **sealed to the receiver's key** when the request carried one (section 6.2).

### 5.4 Errors the UI must handle

Mint unreachable, quote expired, token for a different unit, token from an unknown mint, checksum failed (bad or mixed parts), message too long for this phone (offer parts mode), user cancelled in the SMS app, no SMS app available (offer copy/share), balance cap exceeded. Never leave the user unsure whether money moved.

---

## 6. Honest security and trust caveats (keep these in public descriptions)

### 6.1 What can go wrong

1. **Custody.** A Cashu mint holds the bitcoin behind its ecash. If it vanishes, is hacked, or refuses to redeem, the ecash is lost. Ecash in Sabi stays a capped, opt-in, clearly-labelled beta balance. Sako does not change this.
2. **SMS is not private.** The carrier, anyone with access to the SMS store on either phone, and any app holding SMS-read permission can read a plaintext Sako message. A bearer token read by someone else can be spent by them if they reach the mint first. Metadata (who texted whom, when, how many segments) is visible to the carrier even if the content is sealed.
3. **First to redeem wins.** A token is only safe once swapped at the mint. A leaked or intercepted token is a race. Mitigations: small amounts; receivers auto-claim as soon as they are online; the sender can see whether it was claimed and **revoke** if not; sealed mode and locking (below) make interception useless.
4. **SIM swap and number recycling.** If a number has been taken over or reassigned, the new holder receives the text. Nigerian users are exposed to the same SIM-swap fraud as elsewhere; this document does not claim how common it is. Reuse of the number for a different person is the same problem. Sako cannot detect either.
5. **Replay and duplicates.** A replayed or duplicated SMS cannot be spent twice (the mint refuses the second swap), but it can confuse the UI. The receiver de-duplicates by token secrets, not by message id.
6. **Offline receipt is not final.** An offline receiver cannot confirm the token is unspent. A sender who hands over existing proofs can spend them elsewhere before the receiver is online. The UI must say "pending", never "received".
7. **Fake offline verification.** DLEQ proofs prove the mint signed the proof, not that it is unspent. They also need the mint's public keys, which the receiver can only have if they fetched them while online earlier. A token from a mint the phone has never seen cannot be verified offline.
8. **Spoofed senders and phishing.** The sender number in an SMS can be faked. Never show the sender as verified. Never claim automatically from an unknown mint. Show the mint URL on every claim.
9. **Worthless-mint scam.** Anyone can run a mint and send "tokens" from it. The allow-list (D6) and an "unknown mint" warning are the defence.
10. **Memos.** Memo text travels in the clear and is subject to the GSM-safe rule; it must not contain secrets.
11. **Logging.** Tokens, proofs, secrets, mnemonics and Sako payloads must never be logged, put in analytics, crash reports or Firebase, or committed to git (section 12 repeats this for Claude Code).
12. **Keys.** The cdk-dart `Wallet` takes a mnemonic string. In week 1, Sabi uses a **separate** mnemonic generated for the beta and kept in secure storage, not the main Breez mnemonic. Deriving the ecash seed from the main backup (NUT-13, one backup) needs a written security review before merge, as `docs/CASHU_PLAN.md` already says. **Update 31 Dec 2026:** that review is `docs/ONE_RECOVERY_PHRASE.md`; new wallets derive the ecash phrase from the main phrase with BIP-85.

### 6.2 Making interception harmless (add-ons, in order of effort)

- **Sealed mode (week 4 candidate).** Needs the receiver's public key, which a sender holding only a phone number does not have. The natural source is the **receiver's own NUT-18 payment request**, which can carry the key in the transport tags (section 7). The inner payload is encrypted with the receiver's key. The candidate scheme is **NIP-44 v2** (Nostr encryption), which adds a version byte, a 32-byte nonce, a 32-byte MAC and padding, i.e. at least 65 bytes (about 87 base64 characters) before padding **(from memory of the NIP-44 spec; re-read it in week 2)**. That is roughly one more SMS segment. A leaner AEAD (ECDH + ChaCha20-Poly1305 with a short tag) is an alternative; decide in week 2 after measuring.
- **Locking to the receiver.** Cashu can lock tokens to a public key so only the receiver can spend them: P2PK (legacy NUT-11, pre-v3 keysets) or the v3 `nutroot`/NUT-28 route that NUT-18 now supports in requests. Locked tokens are safe to intercept. They make secrets longer (a JSON secret instead of 64 hex), so the SMS grows; **measure before committing**. This is the preferred long-term protection and is why the NUT-18 request is the right place to start.
- **Passphrase mode (idea, not planned).** Sender and receiver agree a short phrase out of band. Needs a memory-hard KDF; heavy for old phones. Not in the 8-week plan.

---

## 7. Proposed NUT-18 "sms" transport (draft text, for the week 4 upstream draft)

A NUT-18 request carries `t: [Transport]`. This proposes a new transport type:

```json
{
  "t": "sms",
  "a": "+2348012345678",
  "g": [["k", "<receiver public key, 33-byte compressed hex>"], ["s", "1"]]
}
```

- `t = "sms"`; `a` = receiver phone number in E.164; tag `k` (optional) = receiver key for sealing or locking; tag `s` = Sako payload version.
- The payer sends the `PaymentRequestPayload` (or the token) to the number in `a`, encoded as a Sako payload. The receiver's wallet treats it as in-band delivery.
- Privacy: the phone number is inside the request. Requests meant to be public (QR on a shop wall) should not use it unless the owner accepts that.
- Interoperability: NUT-18 already tells wallets that an **empty transport means in-band**, so a wallet that does not know `sms` can still work by copy and paste. Unknown transport types must be ignored by existing wallets; this must be checked against cdk, cashu-ts and Cashu.me before proposing (cdk-dart's `TransportType` enum has only `nostr` and `httpPost`, so cdk would need a change, which is why the plan asks upstream first).
- Encoding of requests in the SMS: use **NUT-26 bech32m (`creqb1…`)** where supported (smaller); fall back to `creqA…`.

### 7.1 Draft question for the Cashu developer chat (NOT posted; Auwal must approve and post)

> Hi all, I'm building Sako, an open-source Dart package that lets a wallet send Cashu tokens and NUT-18 payment requests by SMS (no SMS permission: the app pre-fills the phone's SMS app, and the receiver taps a link or pastes). Cashu tokens are too long for one text (about 220 characters for a one-proof `cashuB`), so Sako uses a compact, lossless encoding with a checksum and multipart framing, and falls back to the raw `cashuB` string for anything it cannot compact. Before I write a NUT, would an `sms` transport type for NUT-18 (type `sms`, target = E.164 number, optional key tag) be welcome, or would you rather this stay an in-band convention outside the NUTs? Also: is there a plan for how `nutroot`/NUT-28 locking interacts with request transports, since locked tokens would make SMS interception harmless? Happy to share the draft spec and size measurements.

---

## 8. Android permissions and Play Store policy

### 8.1 The risk (read this first)

> **SMS permissions are heavily restricted on Google Play.** `READ_SMS`, `RECEIVE_SMS`, `SEND_SMS`, `RECEIVE_MMS` and related permissions are allowed only for an app that is the user's **default SMS, Phone or Assistant handler**, or for a short list of exceptions that are "subject to Google Play review and approval" and only "when there's currently no alternative method". Apps without an approved Permissions Declaration Form can be removed. A wallet that wants to read incoming texts is not a default SMS handler, and "an alternative method" (the SMS intent and Share intent) exists, so **Sako must not request these permissions in any build that could go to Play.** This is the biggest policy risk in the project, and it is why the design is built around intents.

### 8.2 What Sako uses instead

| Need | Approach | Permission | Notes |
|---|---|---|---|
| Send | `ACTION_SENDTO` with `sms:+234…` and the text (Flutter: `url_launcher` with an `sms:` URI, or a tiny platform channel using the `sms_body` extra) | none | The user presses Send in their own SMS app. Play's policy page lists the SMS intent as the way to "initiate a text message" without sensitive permissions. |
| Receive: link | Android App Link (`https://<new-domain>/s#…`, `autoVerify`; domain pending) → opens Sabi | none | Needs `/.well-known/assetlinks.json` on the site. Falls back to the browser page if Sabi is missing. **Unverified:** whether every SMS app linkifies a long URL. |
| Receive: share/copy | `ACTION_SEND` text/plain intent filter and a clipboard check on app resume | none | Foreground only. |
| Receive: paste/scan | in-app | none (camera already requested for QR) | Works for any channel, not only SMS. |
| Choose recipient | existing contacts access (`READ_CONTACTS` is already in the manifest) | already declared | Contacts permission is also sensitive; keep it optional, allow typing a number. |

Not used:

- **SMS User Consent API** (Google Play services). It exists to read **one verification code message** after the user consents. Its documented purpose is one-time-code verification, so using it to deliver value is outside its stated use. Treat as off-limits unless Google documents otherwise; do not build on it.
- **Auto-reading incoming texts** (any permission). See 8.3.
- **Default-SMS-app approach** (Sabi becoming the user's SMS app). Out of scope: it would make Sabi a full messaging app and carry heavy maintenance and review.

### 8.3 Optional, later, sideload-only

Sabi's APKs are also published on GitHub. A separate **sideload flavour** with `RECEIVE_SMS` could auto-detect Sako messages for testers. It must be a different build flavour (different applicationId or clearly separate), never uploaded to Play, and would need its own privacy disclosure. It is **not** part of the 8-week plan and not recommended for v1.

### 8.4 iOS

Send with `sms:` through the system composer (`MFMessageComposeViewController` via `url_launcher`). Receive through a Universal Link, paste, or share. iOS never lets an app read incoming SMS. Details in week 3.

### 8.5 A second Play issue found while reading cdk-dart (not about SMS)

cdk-dart's prebuilt Android libraries are **4 KB-aligned**, but Play requires 16 KB support for apps targeting Android 15+ (updates blocked from 1 Feb 2027). Sabi's `build.gradle.kts` sets `useLegacyPackaging = true` with a comment that this "bypasses the 16KB alignment requirement"; whether that is enough for Play and for real 16 KB devices has **not been verified here**. The Sabi beta APK on GitHub is not affected by Play, but a Play release is. The week 1 task is to measure and record this, and the fix is either a source build with NDK r28+ (16 KB by default) or an upstream request. Sabi currently builds with NDK 27.0.12077973.

---

## 9. The Dart package: `sako`

Pure Dart, null-safe, no Flutter, no native code, MIT licence (same as Sabi). Dependencies: `cbor` (CBOR), `crypto` (SHA-256), `convert`. Sealing, if added, goes in a separate library entry point so the core stays small. Package name rechecked: free on pub.dev on 8 Dec 2026.

```dart
import 'package:sako/sako.dart';

// 1. Encode
final enc = SakoEncoder();
final msg = enc.encodeToken(
  'cashuBo2FtcWh0dHBz...',        // standard V4 token string
  options: SakoOptions(mode: SakoMode.auto, includeDleq: false),
);
msg.segmentCount;                  // how many SMS segments this costs
msg.frames;                        // List<String>: ready-to-send texts (1 or n)
msg.linkFor(Uri.parse('https://<new-domain>/s'));  // Mode L (domain pending)

// 2. Decode / reassemble (one text at a time, any order)
final asm = SakoAssembler();
final p = asm.add(incomingText);   // SakoProgress: received, total, complete
if (p.complete) {
  final SakoPayload payload = asm.take();      // SakoToken | SakoRequest
  final String cashuB = (payload as SakoToken).toCashuB();   // standard token
}

// 3. Utilities
Gsm7.isSafe(text); Gsm7.segments(text);
SakoPayload.parse(rawTextOrLink);  // accepts link, frame, "cashu:cashuB...", "cashuB...", "creq..."

// 4. Payment request transport model (NUT-18 "sms")
final t = SmsTransport(number: '+2348012345678', keyHex: '02ab...');
```

Design rules:

- **Never touches the network, files or secrets.** Takes strings and returns strings.
- **Lossless or raw.** Compact only if the round trip is exact (section 4.3); otherwise raw.
- **No logging.** Exceptions never include token contents.
- **Typed errors**: `SakoChecksumError`, `SakoUnsupportedVersion`, `SakoIncomplete`, `SakoNotGsmSafe`.
- **Test vectors** in `test/vectors/*.json`: real tokens produced by cdk-dart on the test mint (no proofs that hold value; testnut sats are not real), plus hand-written edge cases (empty memo, multiple keysets, NUT-10 secret, unknown `si` field, UCS-2 memo).
- Property tests: random token → encode → shuffle frames → assemble → equals original.
- Versioning: `0.x` until at least one other wallet has tried it. The wire version byte lets later versions coexist.

Where cdk-dart fits: Sabi's adapter calls `Token.decode(...).encode()` to get the standard string, hands it to Sako, and on receive passes Sako's rebuilt string to `Wallet.receive`. The package itself never imports cdk.

---

## 10. How Sako plugs into Sabi

- Existing: `lib/features/cashu/domain/cashu_wallet.dart` (abstract `CashuWallet`), `data/fake_cashu_wallet.dart`, `presentation/providers/cashu_providers.dart` (always the fake today), `presentation/screens/ecash_beta_screen.dart`, `lib/config/feature_flags.dart` (`SABI_ECASH_BETA`, off by default), tests in `test/cashu/`.
- Week 1 adds `CdkCashuWallet` behind the same flag (see `docs/SAKO_CLAUDE_CODE_WEEK1.md`). `FakeCashuWallet` stays for UI tests.
- Weeks 3 to 5 add `lib/features/sako/` (a feature folder of its own; week 3 put the URI builder, send flow, inbound router, controllers and platform bridge there; week 5 adds the styled send and claim screens) and the Android manifest entries for the App Link and the share filter. No SMS permission is added.

---

## 11. Week-by-week breakdown (**estimates**, not commitments)

The plan dates run Monday to Sunday and weeks 2 and 3 fall over the holidays. Auwal does the heavy coding in Claude Code; the product-lead bot drafts specs, tracks Notion and prepares announcement drafts for approval.

| Week | Dates (proposed) | Work | Output |
|---|---|---|---|
| 1 | 14 to 20 Dec | Real Cashu in Sabi: `CdkCashuWallet` with cdk-dart v0.18.7 behind `SABI_ECASH_BETA`, tested against the test mint; record APK size, 16 KB alignment, build time; real token-size measurements; update `docs/CASHU_PLAN.md`. Also: this spec, and the (unposted) upstream question for Auwal to approve. | Draft PR, measurements, spec |
| 2 | 21 to 27 Dec | `sako` 0.1 core: compact codec, GSM-7 checks, framing, reassembly, checksum, vectors and property tests. Decide sealing scheme after measuring. (Lighter holiday week.) | Package in a repo, tests green |
| 3 | 28 Dec to 3 Jan | Android and iOS flows: `sms:` send, App Link, share filter, paste, test matrix across SMS apps. Needs `assetlinks.json` on the site. (Holiday week.) | Working send and claim on a debug build |
| 4 | 4 to 10 Jan | Offline safety: "pending until online" and auto-claim, offline DLEQ check (`verifyTokenDleq`, needs cached keys), sealing or locking prototype, draft the NUT-18 `sms` transport text. | Draft NUT text, offline behaviours |
| 5 | 11 to 17 Jan | Sabi integration: Send by SMS and Receive by SMS in the ecash beta screen, English plus Hausa and Yoruba (reviewed strings), small caps (Auwal sets them), tagged beta APK on test mints. | Beta APK |
| 6 | 18 to 24 Jan | Go public **only with Auwal's OK**: NUT pull request on `cashubtc/nuts`, and if maintainers agree a cdk PR for the transport type; publish `sako` 0.1 on pub.dev. | PRs, pub.dev release |
| 7 | 25 to 31 Jan | Field test with volunteers (BitDevs Kaduna) on low-data phones: delivery, segment limits, MMS conversion, App Link behaviour. Publish only measured results. | Test report |
| 8 | 1 to 7 Feb | Docs, example app, demo video, announcement drafts (drafts only), grant evidence pack for Btrust (applications reopen January 2027) and OpenSats (around Feb 2027). | Launch kit |

**Week 2 status (15 Dec 2026, branch `sako/core-and-flows`).** `packages/sako` 0.1 exists (pure Dart, no runtime dependencies, not published). It implements sections 4.3 and 4.4 with the changes listed in its `README.md` ("Differences from the week 1 spec"): CRC-32 payload and CRC-16 frame checksums, a one-frame form `SAKO1.<payload>.<fcs>`, parts of at most 153 characters, DLEQ stripped by default, exact-string round trip or raw fallback. On tokens shaped like the real Appendix A tokens it measured 153 characters (1 SMS) for 1 proof, 593 (4 SMS) for 6 and 769 (6 SMS) for 8. The sealing decision is in `docs/SAKO_SEALING.md`: plain tokens in v1, P2PK locking with a compact encoding recommended for week 4. App code does not use the package yet.

**Week 3 status (15 Dec 2026, branch `sako/core-and-flows`, done ahead of the plan dates).** What exists and was checked on this Linux box (no phone, no Mac):

- `lib/features/sako/`, all behind a new compile-time flag `FeatureFlags.sakoBeta` (`--dart-define=SABI_SAKO_BETA=true`, off by default). The old `SABI_ECASH_BETA` flag no longer exists (Ecash shipped to everyone in 1661c6b0), so Sako has its own.
- `sms:` URI builder (Android `sms:<n>?body=`, iOS `sms:<n>&body=`, strict percent-encoding), a "Send part 2 of 4" state machine, copy (sensitive clipboard, cleared after 60 s) and share fallbacks per part and for the whole block, through `url_launcher` and `share_plus`. No SMS permission and no SMS code (a test scans every manifest and the Kotlin, Swift and Dart sources).
- One inbound router for links, Android shares and the clipboard/paste field. It tracks any number of partial transfers ("Have 2 of 4, missing 3 and 4") in `shared_preferences` with a 3-day expiry, and reports damaged, conflicting and mixed-up parts. A complete token is never written to storage. Claiming happens only on a tap, through the existing `EcashService.redeemToken`, which keeps the allow-list, cap and history.
- Riverpod `SakoSendController` and `SakoReceiveController` for the week 5 screens, plus a plain debug screen on the Ecash screen (flag on only).
- Android: a disabled-by-default `SakoInboundActivity` with the share filter, a `sako:` scheme filter and an https App Link filter whose host is one placeholder (`sako-app-link-host.invalid`). Flag-on builds enable it at runtime. iOS: `sako:` URL scheme only. `flutter build apk --debug` passes and the merged manifest has no SMS/MMS permission.
- Test matrix template across SMS apps: `docs/SAKO_TEST_MATRIX.md` (every cell NOT TESTED).

Not done, and needs a real phone or the domain: every row of the test matrix (prefill limits, newlines, link detection, splitting, MMS conversion, long-press copy, share to Sabi); whether the trampoline brings the existing Sabi task forward on real launchers; App Link verification (no domain; `assetlinks.json` template in `docs/SAKO_APPLINKS_PENDING.md`); iOS Universal Links and the share extension (deferred); the iOS Swift changes were not compiled (no Mac). The spec's "clipboard check on resume" prompt (5.2) is week 5 UI: the controller reads the clipboard only when asked.

Known schedule risks: the cdk-dart native-assets build may not work cleanly with Flutter 3.38.3 and the existing Breez native build (week 1 spike); the 16 KB issue may force a source build; upstream maintainers may prefer a different design (the week 1 question lowers that risk); a solo maintainer over the holidays.

---

## 12. Week 1 acceptance criteria

Week 1 delivers real Cashu in Sabi (the foundation) plus this spec. It does **not** write any SMS code. The step-by-step prompt is `docs/SAKO_CLAUDE_CODE_WEEK1.md`.

**A. Real Cashu behind the flag (Claude Code PR)**

- A1. `pubspec.yaml` depends on `cdk` from `https://github.com/cashubtc/cdk-dart` at `ref: v0.18.7`, with `environment.sdk` raised to `^3.10.0`. `flutter pub get`, `flutter analyze --no-fatal-infos` and `flutter test` pass, and CI's Flutter 3.38.3 still resolves (or the Flutter pin is changed deliberately and noted).
- A2. `CdkCashuWallet implements CashuWallet` exists, is used by `cashuWalletProvider` **only when `FeatureFlags.ecashBeta` is on**, and `FakeCashuWallet` remains for UI tests. The flag is still off by default and the default build behaves as before.
- A3. Against the test mint (`https://testnut.cashudevkit.org`), a live test (skipped unless an environment variable names the mint) proves: mint quote → pay → mint; send token; receive token on a second wallet; melt a Lightning invoice; and that sending the same token twice fails the second time. No real funds are used and the mint allow-list contains only the test mint.
- A4. The ecash seed in week 1 is a **separate generated mnemonic** kept in secure storage (never the main wallet mnemonic), never logged. No derivation from the main seed is attempted. *(Superseded 31 Dec 2026 by `docs/ONE_RECOVERY_PHRASE.md`: BIP-85 derivation from the main phrase.)*
- A5. Measurements recorded in `docs/CASHU_PLAN.md`: debug APK size with and without the dependency, size of `libcdk_ffi_dart.so` in the APK, build time with and without, and the result of `readelf -lW` on the packaged library (16 KB alignment yes or no). Signed release size is left for Auwal's release build and listed as a TODO.
- A6. `docs/CASHU_PLAN.md` is updated: phase 2 now uses cdk-dart (the `rust/sabi_cashu` and flutter_rust_bridge plan is replaced), with the cdk-dart version, the NUT commit targeted, and the open items (16 KB, seed derivation review, cap decision).
- A7. **Real token sizes** (replacing the synthetic table in section 4.2): a test or script prints, for amounts 1, 10, 100, 1000 and 5000 sats from the test mint, the proof count and the length of the `cashuB` string, with and without DLEQ proofs if cdk-dart returns them. Paste the results into this spec's Appendix A in the same PR.
- A8. No keys, seeds, tokens, mnemonics, `.env` or config files are committed; a staged-diff scan is clean (step 8 of the prompt).

**Status on 15 Dec 2026 (branch `sako/week-1`).** The A criteria were written before the Ecash branch existed. That branch already ships a real CDK wallet (Rust crate `rust/sabi_cashu` on CDK 0.18.7, bridged with flutter_rust_bridge), so the owner decided to keep it and not add cdk-dart. Details and numbers: `docs/CASHU_PLAN.md`, "Phase 2 results, week 1".

- [ ] A1 **Changed.** No cdk-dart dependency and no Dart SDK raise (cdk-dart was evaluated and is not needed). `flutter pub get`, `flutter analyze --no-fatal-infos` (0 errors, 0 warnings, 4 infos) and `flutter test` (725 passed, 5 skipped, 0 failed) pass on Flutter 3.41.9 / Dart 3.11.5. CI's Flutter pin was not changed or re-checked here.
- [x] A2 **Satisfied by existing code, with a change.** `CdkCashuWallet implements CashuWallet` exists and `FakeCashuWallet` remains for tests. The `SABI_ECASH_BETA` flag no longer exists: the Ecash commit made ecash visible to everyone with a "Show Ecash" setting to hide it, so "off by default" no longer holds.
- [x] A3 **Met** by `rust/sabi_cashu/tests/live_test_mint.rs` (skipped unless `SABI_TEST_MINT_URL` is set; refuses any mint but the test mint): mint quote, paid, mint; send; receive in a second wallet; the same token received twice fails (`tokenAlreadySpent`); melt of a 5-sat test invoice paid. The test uses its own allow-list of only the test mint. **Changed:** the app's allow-list is no longer "only the test mint"; it holds three built-in real mints (Minibits the default) plus user-added mints (see `docs/CASHU.md`).
- [x] A4 **Satisfied by existing code.** Separate generated 12-word mnemonic in secure storage (`sabi_ecash_beta_mnemonic_v1`), never the Breez mnemonic, never logged; no derivation from the main seed.
- [x] A5 **Met, adapted.** The library is `libsabi_cashu_ffi.so`, not `libcdk_ffi_dart.so`. Debug APK size with and without, library size, build time and `readelf -lW` alignment are in `docs/CASHU_PLAN.md`. Signed release size: TODO for Auwal.
- [x] A6 **Changed.** `docs/CASHU_PLAN.md` keeps the flutter_rust_bridge plan (it is what shipped) and records why cdk-dart was not adopted, the CDK version (0.18.7) and the open items. The NUT commit targeted is not recorded (CDK 0.18.7 is the pin).
- [x] A7 **Met.** Real sizes from the test mint, with and without DLEQ, are in Appendix A.
- [x] A8 **Met.** The step 8 staged-diff scan was run before every commit and was clean.

**W3. Week 3 status (Android and iOS flows), 15 Dec 2026**

- [x] `sms:` send with a pre-filled body on Android and iOS, no SMS permission, one launch per part, copy and share fallbacks. Unit-tested; **not tried in any SMS app**.
- [x] Share filter (`ACTION_SEND text/plain`), `sako:` links and paste all go through one router with persisted, expiring partial transfers, and claim through the existing ecash service. Unit-tested with the fake wallets and synthetic tokens; **not tried on a device**.
- [ ] App Link: filter in place with a placeholder host; **blocked on the new domain** (January 2027) and `assetlinks.json`.
- [ ] iOS: `sako:` scheme only; Universal Links pending the domain; share extension deferred; Swift **not compiled here**.
- [ ] Test matrix: template only, nothing measured (`docs/SAKO_TEST_MATRIX.md`).
- [x] With `SABI_SAKO_BETA` off the app behaves as before: no Sako UI, the Android entry point stays disabled, and no inbound text is read (tests).

**W4. Week 4 status (offline safety), 15 Dec 2026, branch `sako/offline-and-screens`**

- [x] **Pending until online.** A complete token that cannot be claimed (offline, mint down, mint not in the list, over the beta cap) is saved encrypted in the platform keystore (`flutter_secure_storage`, never `shared_preferences`, never logged) and shown in the receive state without its token text. A claimer retries with backoff (30 s, 1 min, 2 min, up to 1 h) at app start, every minute and when the app comes back to the front, through the existing `EcashService.redeemToken` (allow-list and cap apply). Already spent is dropped; invalid tokens are marked rejected and never retried; a token from an unlisted mint waits until the user adds the mint. No connectivity plugin was added. The user can delete any saved token. Unit-tested with stubs; **not tried on a phone or with a real flaky network**.
- [x] **Offline DLEQ check (NUT-12).** Pure Dart (pointycastle, no bridge regeneration): `SakoDleqVerifier` checks each proof's DLEQ against mint keys cached while online (`GET /v1/keys`, refreshed every 6 hours for the user's mints). Results are valid, invalid (the token is refused and not claimed) or unverifiable (no DLEQ, no cached keys, unreadable); unverifiable is not treated as fraud. Verified against tokens and keys produced by CDK 0.18.7 from an in-process mint (`test/sako/vectors/dleq_inprocess.json`), plus tampered proofs, wrong keys, stripped tokens and the NUT-00 hash_to_curve vector. This proves the mint signed the proofs, not that they are unspent. Strip-by-default stays: a sender only includes DLEQ if the user chooses "verifiable offline" (the week 5 screen offers that switch).
- [~] **Locking prototype.** Rust-level only (see docs/SAKO_SEALING.md section 6): lock to a public key and claim with the key, tested against an in-process CDK mint. NUT-18 request parser done. **Not in the Dart app**, and the key-management question is open for Auwal.
- [x] **NUT-18 sms transport text**: `docs/SAKO_NUT_DRAFT.md`, documentation only, **not posted anywhere**.

**W5. Week 5 status (screens), 15 Dec 2026, branch `sako/offline-and-screens`**

- [x] **Send by SMS** and **Receive by SMS** screens in the ecash area (`lib/features/sako/presentation/sako_send_screen.dart`, `sako_receive_screen.dart`), in the redesign style (dark canvas, white primary buttons, orange only for sats, `showSabiBottomSheet`, `SabiPrimaryButton`). Entry buttons on the ecash beta screen, only when `SABI_SAKO_BETA` is on.
- [x] **Strong plain-token warning** on every send: the text is bearer money, anyone who reads it can spend it, and it is sent to a test mint only. Paste and share paths on receive show the amount and mint before anything is claimed.
- [x] **Strings:** 61 `sako*` keys in English. Hausa and Yoruba entries are **English placeholders** flagged `TODO(l10n)` in the ARB descriptions, not translations. Review list: `docs/SAKO_L10N_REVIEW.md`.
- [x] **Send cap:** `lib/config/sako_limits.dart`, `SakoLimits.maxSendSats = 5000` (5,000 sats per SMS send, chosen after Auwal said "Set the limits your self" on 16 Dec 2026). The effective limit is the smaller of this and the existing ecash beta cap. It was previously an unset placeholder (question 4).
- [x] Tests: widget tests for both screens and for the limit; test mints only.
- [ ] Not done: anything on a real phone, real SMS apps, real mints, iOS compile.

**B. Spec and questions (this PR)**

- B1. Auwal has read `docs/SAKO_SPEC.md` and answered the questions in section 13, or says "go with defaults".
- B2. The upstream question (7.1) has been **approved and posted by Auwal**, or consciously deferred. The bot never posts it.

---

## 13. Open questions for Auwal

Questions 1 to 3 were answered by the owner; 4 to 8 are still open.

1. **DECIDED (15 Dec 2026):** the name is **Sako** (Hausa `saƙo`, "message"), final. (D8)
2. **DECIDED (15 Dec 2026):** v1 uses **intents only, with no SMS permissions**. Receiving is by tapping a link, sharing to the app or pasting; there is no automatic detection. (D1)
3. **DECIDED (15 Dec 2026):** v1 sends **plain tokens with strong warnings and small limits**; locked tokens are planned for week 4. (D2)
4. The per-user ecash cap: Auwal's number, set before any real-mint beta (week 5). (D7)
5. Which third-party mint(s) to allow-list for the real beta: needs reading their track record and terms; none are chosen here.
6. Are you comfortable posting the upstream question yourself (7.1), or want it as an X/Nostr draft instead?
7. `assetlinks.json` (and the iOS `apple-app-site-association`) for the **new** domain chosen in January 2027; `sabiwallet.online` and `sabiwallet.xyz` are not being renewed. Templates and the change list: `docs/SAKO_APPLINKS_PENDING.md`.
8. Legal: a Nigeria check is still needed before any real-money beta (not researched here).

---

## Appendix A: measured token sizes (measured 15 Dec 2026)

**(measured)** with `rust/sabi_cashu/tests/live_test_mint.rs` against the test mint `https://testnut.cashudevkit.org` (cdk-mintd 0.18.0; wallet: `sabi_cashu` on CDK 0.18.7, `send_token` with CDK's default `SendOptions`). The test printed only proof counts and string lengths. The mint's active `sat` keyset has denominations 1 to 2^31 and charges `input_fee_ppk` 100.

| Amount (sats) | Proofs | `cashuB` chars | With DLEQ chars | Notes |
|---:|---:|---:|---:|---|
| 1 | 1 | 238 | 382 | The second wallet could **not** receive it: the mint's input fee (rounded up to 1 sat) eats the whole token. |
| 10 | 2 | 386 | 674 | Received 9 sats (1 sat input fee). |
| 100 | 3 | 538 | 970 | Received 99 sats. |
| 1000 | 6 | 994 | 1858 | Received 999 sats. |
| 5000 | 8 | 1298 | 2450 | Received 4999 sats. 8 proofs, not the minimum 5 (4096+512+256+128+8): CDK sent proofs the wallet already held. |

How to read the columns:

- **With DLEQ** is the token exactly as `send_token` returns it today. CDK 0.18.7 keeps the mint's DLEQ proofs on every proof and puts them in the token; it has no send option to leave them out, and `sabi_cashu` exposes none.
- **`cashuB` chars** (without DLEQ) is the same token re-encoded offline through `cdk` (`TokenV4`, every proof's `dleq` set to `None`), measured in the test. That token was not itself sent or received.
- Every proof's DLEQ added exactly 144 characters (108 bytes) in every row.

Compared with the synthetic table in section 4.2: without DLEQ the real tokens are only slightly bigger (238 vs 222 chars for 1 proof, 1298 vs 1244 for 8 proofs), mostly because the test mint's URL is longer than `https://mint.example.com`. With DLEQ the synthetic column underestimated: real DLEQ tokens are about 1.6 to 1.9 times the size without (2450 vs 1793 chars for 8 proofs), and because CDK includes DLEQ by default, a Sako sender has to strip it on purpose to get the section 4.2 "no DLEQ by default" sizes. Proof counts can also exceed the set bits of the amount (5000 sats gave 8 proofs), and with a fee-charging mint a 1-sat token is not receivable at all unless the sender adds the fee.

## Appendix B: sources

- NUT-00 token format: https://github.com/cashubtc/nuts/blob/main/00.md
- NUT-18 payment requests: https://github.com/cashubtc/nuts/blob/main/18.md
- NUT-16 animated QR: https://github.com/cashubtc/nuts/blob/main/16.md · NUT-26 bech32m requests: https://github.com/cashubtc/nuts/blob/main/26.md
- cdk-dart: https://github.com/cashubtc/cdk-dart (v0.18.7) · CDK: https://github.com/cashubtc/cdk
- Test mint: https://testnut.cashudevkit.org
- Play SMS and Call Log policy: https://support.google.com/googleplay/android-developer/answer/10208820
- Play 16 KB page size requirement: https://developer.android.com/guide/practices/page-sizes
- SMS User Consent API (purpose: verification codes): https://developers.google.com/identity/sms-retriever/user-consent/overview
- Seam (prior art, SMS as a manual channel): https://github.com/thatlinuxguyyouknow/seam
- Bitcoin Design guide, ecash by text message: https://bitcoin.design/guide/how-it-works/ecash/introduction/
