# Ecash (Cashu) beta

Status: **beta, on for everyone** (users can hide it in Settings → Show
Ecash). Sabi ships three built-in mints, Minibits the default; users can add
more by URL. Plan and history:
[`CASHU_PLAN.md`](CASHU_PLAN.md); product spec: [`SAKO_SPEC.md`](SAKO_SPEC.md).

> **Beta – ecash is custodial to the mint.** The mint holds the bitcoin
> behind the ecash; if it disappears the ecash is lost. Tokens are bearer
> money: anyone holding a token string can claim it. Sabi does not run or
> vouch for any mint. The built-in mints below move real sats; the app tells
> users to keep small amounts and spread them across mints.

### Built-in mints

Each was checked to answer `GET /v1/info` with `sat` over `bolt11` (mint
and melt) on 2026-12-13:

| Mint | URL | Notes |
|---|---|---|
| Minibits (default) | `https://mint.minibits.cash/Bitcoin` | cdk-mintd; also on-chain; says it is beta, for small amounts |
| Kashu | `https://kashu.me` | Nutshell; lists `https://kashu.me` as its own URL |
| cashu.chat | `https://mint.cashu.chat` | Nutshell |

A generic "Cashu mint" was left out: no official production mint exists,
and the one named "Cashu mint" (`cashu.mutinynet.com`) runs on Mutinynet
(signet), not real bitcoin.

## The test mint is a FakeWallet (free test sats, no real payments)

`https://testnut.cashudevkit.org` runs CDK's *FakeWallet* backend ("These are
not real sats for testing only"). Checked with curl on 2026-12-09:

- `POST /v1/mint/quote/bolt11` returns an `lnbc…` invoice that looks like a
  mainnet invoice but is fake (its payment secret is a repeated pattern); no
  real Lightning node can pay it. Paying it from Breez always fails.
- The quote turns `UNPAID → PAID` **by itself** about 3 s later, without any
  payment.
- Melt quotes are accepted for any invoice (fee reserve 1) and the mint
  "pays" them without sending real sats.

So the app treats it as a **test mint** (`EcashMintProfile.isTestMint`,
`lib/features/cashu/domain/ecash_mint_profile.dart`, the one place that
decides this; derived from each mint's URL, so it is per mint). The rules
below apply when the **active** mint is the test mint:

- **Add** is "Get free test sats": request the quote, poll it every 1 s for
  up to 30 s until PAID, then mint. `LightningPayer.payInvoice` is never
  called and the main wallet balance is not checked. The screen says "Test
  sats – the test mint hands out free play sats, nothing is paid from your
  wallet". History rows read "Free test sats".
- **Withdraw to my Lightning wallet** is off ("Test sats can't be withdrawn
  to real Bitcoin"; `withdrawInvoice` refuses). Paying a pasted invoice is
  still possible but the confirm step says "Test mint: no real Lightning
  payment is made and no real sats move", and the row reads "Test withdraw".
- The balance card shows a "Test sats" chip.

### Real (user-added) mints

For any mint not in `EcashMintProfile.testMintUrls` (`isTestMint == false`),
i.e. every mint the user added (see "Real mints" below), when it is the
active mint:

- **Add** pays the mint's invoice from the main Breez wallet. Before asking
  for a quote, the service checks `LightningPayer.availableSats()` (Breez
  balance) and refuses if it is below the amount plus a fee reserve
  (`EcashLimits.lightningFeeReserveSats`: 1 %, at least 5 sats), e.g. "You
  have 25 sats in your main wallet. Adding 2,000 sats needs about 2,020 sats
  including the Lightning fee. Enter a smaller amount."
- If the payment fails, the Breez error is turned into a short reason
  (`lightningFailureReason`: not enough sats, no route, timeout, invalid or
  expired invoice, wallet not ready; otherwise the error text trimmed to 120
  characters with invoices, tokens, long hex/base64 and mnemonic-like word
  runs redacted). It is shown to the user and stored in the history note.
  The entry is closed as failed (never resumed); the mint quote just stays
  unpaid. A *pending* payment keeps the entry pending and it is finished the
  next time the screen opens.
- Withdraw to the main wallet and paying invoices move real sats (real
  melt); the confirm step shows the mint's fee reserve and the total.
- The Add screen shows the custodial risk copy (below).

## Real mints

### Risk copy

Shown when adding a mint and on the Add screen of a real mint
(`ecashMintRiskCopy`, `ecash_mint_screens.dart`):

> This mint holds your sats. If it goes offline, disappears or is hacked you
> can lose them. Only add mints you trust and keep amounts small. Sabi does
> not run or vouch for any mint.

There is no list of suggested mints and no example mint URL; the URL field
hint is a neutral `https://…`.

### Adding a mint

**Profile → Wallet → Ecash (beta) → "Mint: … Change" → Add a mint**, or
"Add this mint?" on a token from an unknown mint.

1. The URL is checked offline by `EcashMintUrl.parse`
   (`lib/features/cashu/domain/ecash_mint_url.dart`): `https://` only (a
   missing scheme gets `https://`; `http://` and other schemes are refused),
   no user name/password, no `?`/`#`, no `localhost`, `.local`,
   `.internal` and similar names, no single-label hosts, no private,
   loopback, link-local, CGNAT, multicast or documentation IPv4/IPv6
   addresses (incl. IPv4-mapped IPv6 and numeric forms like `2130706433`).
   It is normalised: lower-case scheme and host, default port and trailing
   slashes dropped, path kept.
2. `GET <url>/v1/info` (NUT-06) is fetched by `HttpEcashMintInfoFetcher`
   (`lib/features/cashu/data/http_mint_info_fetcher.dart`, Dart `http`,
   behind the injectable `EcashMintInfoFetcher`): 10 s timeout, redirects
   not followed, body limited to 256 KB, and the host's resolved addresses
   must all be public.
3. `EcashMintInfo.parse` (`ecash_mint_info.dart`) reads name, description
   (cleaned of control/bidi characters and truncated to 160 characters),
   version, the NUTs it supports (shown as chips such as "NUT-04 Mint",
   "NUT-09 Restore", "NUT-12 DLEQ proofs") and its units.
4. The confirmation card shows all of that with the risk copy. A mint
   without unit `sat`, or without NUT-04 **and** NUT-05 `bolt11`/`sat`
   (or with them disabled), is shown with the reason and **cannot be
   added** ("This mint does not use sats (units: usd). Sabi only supports
   sat mints."). A mint without NUT-09 can be added but gets a warning that
   the recovery words may not bring its ecash back.
5. "Add mint" stores it (not active yet).

### Mint list and the allow-list model

- The list (`EcashMintList`, `ecash_mints.dart`) is: the built-in mints
  (minus any the user removed), then user-added mints. One is the
  **default** (active), Minibits unless the user picks another. Beta lists
  (version 1) keep the test mint and the user's mints, and move the default
  to Minibits. It is stored in secure storage as JSON (`sabi_ecash_beta_mints_v1`,
  `SecureEcashMintStore`) with the active mint. Stored URLs are re-checked
  with `EcashMintUrl` on load; anything invalid is dropped.
- **This list is the allow-list.** Rust no longer has a built-in list:
  `EcashWallet.open`, `EcashWallet.forMint`, `decode_token` and
  `is_mint_allowed` take `allowed_mints` from Dart and still reject any
  mint not in it (`MintNotAllowed` → `CashuErrorCode.mintNotAllowed`); only
  `https://` entries can match, and an empty list allows nothing.
- The **mint picker** (`showEcashMintPicker`, a bottom sheet) lists every
  mint with its icon, URL, online status, balance and a Default pill, plus
  "Add mint by URL". Tapping a mint opens `EcashMintDetailScreen`: what the
  mint says about itself (`/v1/info`: about text and warnings, methods,
  NUTs, contact, software, terms), Set as default and Remove mint. Add, Send and Withdraw use the
  active mint; the balance card shows the active mint's balance, "All
  mints: N sats" when there are several, and the cap for all mints.
- **Remove**: blocked while the mint holds ecash and for the default mint.
  At 0 sats it asks for confirmation in a bottom sheet; if the balance
  can't be read, the sheet warns that the ecash stays with the mint and can
  be recovered by adding the mint again and restoring with the recovery
  words. A removed built-in mint stays removed until it is added again.

### One key, one database, one CDK wallet per mint

All mints share the one ecash key and one SQLite file. The Rust crate
opens the default mint's wallet (`EcashWallet.open`) and a sibling per other
mint (`EcashWallet.forMint`, same seed and DB; CDK keeps proofs, quotes and
NUT-13 counters per mint and keyset). `EcashServiceImpl` holds one
`CashuWallet` per mint, opened on demand by `CdkEcashWalletOpener`.
History rows record their mint (`mintUrl`; older rows count as test mint),
so a pending mint is finished at its own mint even after switching.

### Receiving from other mints

A token from a listed mint is claimed **at that mint** (not necessarily the
active one). A token from a mint not in the list is still never claimed
(spec D6): the Receive screen says its value is unknown and offers **"Add
this mint?"**, which opens the same add-mint check, card and risk copy with
the token's mint filled in; after adding, the token can be claimed.

## Turning it on and off

Ecash is on for everyone (the old `SABI_ECASH_BETA` flag is gone). It shows
as a wallet card, under Receive and under **Profile → Wallet → Ecash**.
**Settings → Show Ecash** hides the card and the Receive option; while it
is hidden the native library is not loaded and no ecash key is created.

## What it does

| Action | Flow |
|---|---|
| **Add** (mint) | Test mint: amount → mint quote → poll until the mint marks it paid by itself → mint proofs; nothing is paid. Real mint: amount → main-wallet balance check → mint quote → the mint's BOLT11 invoice is paid from the main Breez wallet (`BreezSparkService.sendPayment`) → poll quote → mint proofs. If the payment is pending or the mint is slow, the entry stays *pending* and is finished automatically next time the screen opens. |
| **Send** | amount → `cashuB…` token shown as QR, with copy and share. |
| **Receive** | paste or scan a token → shows amount and mint (decoded offline) → claim at the token's mint. Tokens from mints not in the user's list are shown as unknown and are **not** claimed (spec D6); "Add this mint?" offers to add it. |
| **Withdraw / pay** | either "To my wallet" (creates an invoice in the Breez wallet for an amount; real mints only) or "Pay invoice" (paste/scan BOLT11) → melt quote with fee reserve → confirm → melt. On the test mint only "Pay invoice" is offered, labelled as a test. |
| **Mints** | list with per-mint balance, choose the active mint, add (URL → `/v1/info` → confirm card), remove. |
| Balance + activity | active-mint balance, total over all mints, cap ("Beta limit (all mints): N sats (about ₦20,000)"), and a persisted list of mint/send/receive/melt. Completed rows are signed (+ green / − ); failed rows are red with a "Failed" chip, no sign and a struck-through amount; pending rows have a "Pending" chip. The reason wraps under the row and tapping a row opens its details (status, amount, fee, time, full note). |

## Rules

- **Mint allow-list:** the user's mint list (test mint + mints the user
  added after the checks above), passed from Dart and enforced in Rust (any
  other mint → `MintNotAllowed`, mapped to
  `CashuErrorCode.mintNotAllowed`). See "Mint list and the allow-list
  model".
- **Key:** a separate 12-word BIP-39 mnemonic generated from OS randomness on
  first use and stored with `flutter_secure_storage`
  (`sabi_ecash_beta_mnemonic_v1`). It is not derived from, and never equal
  to, the main wallet seed (spec A4). It is never logged. It can be backed
  up and restored from the Ecash screen (see below).
- **Balance cap:** the spec (D7) leaves the number open, so the beta uses one
  constant, `EcashLimits.betaCapNgn = 20000` (₦20,000, the CASHU_PLAN
  proposal) in `lib/features/cashu/domain/ecash_limits.dart`, converted to
  sats with `RateService.getBtcToNgnRate()`. It applies to the **total over
  all mints** (test and real together): `EcashServiceImpl._requireUnderCap`
  sums every listed mint's balance, so minting or receiving at any mint
  that would push the total over the cap is refused before any money moves
  (e.g. 600 + 300 sats at two mints with a 1,000-sat cap: adding 200 at
  either is refused, 100 is fine). A removed mint's ecash no longer
  counts.

## Recovery words: backup and restore

The ecash key's own 12 words (not the main wallet's) can be written down and
used to get the ecash back. Both are under the **⋯** button on the balance
card of the Ecash screen.

**Back up recovery words** (`EcashBackupScreen`,
`lib/features/cashu/presentation/screens/ecash_recovery_screens.dart`):

1. Warning: "These words control your ecash. Anyone with them can take it.
   Sabi cannot recover them. Never share them or type them anywhere else."
2. "Show my words" asks for the device lock (biometric/PIN/pattern), falling
   back to the app PIN, via the main wallet's
   `SeedPhraseSecurity.authenticate`.
3. The 12 words are shown numbered (`SeedWordGrid`, same as the main
   wallet). FLAG_SECURE (`SeedPhraseSecurity.enableSecureScreen`, the
   `setSecureScreen` call on `com.sabiwallet.app/background` in `MainActivity.kt`)
   is on from the reveal until the screen closes. If the app goes to the
   background the words are dropped and need a new unlock; the flag is
   deliberately kept on until the screen closes so the recent-apps preview
   never shows them.
4. The user types 3 words at random positions. A wrong answer asks the same
   positions again; after 3 wrong answers new positions are picked. The
   logic is `EcashBackupQuiz` (`lib/features/cashu/domain/ecash_backup_quiz.dart`,
   injectable `Random`).
5. On success the time is stored in secure storage
   (`sabi_ecash_beta_backed_up_at_v1`, `SecureEcashWalletStateStore`), not
   in the activity history.

Until then the Ecash screen shows an **"Ecash not backed up"** banner
(always, whatever the balance); tapping it opens the backup. A newly
generated key clears the flag.

**Restore from recovery words** (`EcashRestoreScreen`, logic in
`EcashRecovery`, `lib/features/cashu/application/ecash_recovery.dart`):

- Input: 12 words separated by spaces, checked against the BIP-39 English
  list and checksum (the app's `bip39` package). Errors name word positions,
  never the words.
- It **replaces** the ecash wallet on this device. With a zero balance it
  just goes ahead. With a balance it needs a confirm box, and it is
  **blocked** if the current words were never backed up ("Back up current
  words" opens the backup). Restoring the same words as the current wallet
  needs neither.
- Restore runs at **every mint in the user's list** (one new SQLite file,
  one CDK wallet per mint, totals added up). A mint that is not in the list
  is not searched: on a new phone, add the mints first, then restore (or
  restore again with the same words, which needs no confirmation). If any
  listed mint fails, the whole restore fails and nothing changes. The
  replace gate uses the total balance over all mints.
- The words open a new CDK wallet in **new files**
  (`wallet-<id>.sqlite`, `history-<id>.json`; the original install uses
  `wallet.sqlite` / `history.json`) and run CDK's NUT-09 restore of the
  NUT-13 deterministic secrets (`EcashWallet.restore()`, already in the FFI;
  no Rust change was needed). Only after that succeeds are the words stored,
  then the wallet id (`sabi_ecash_beta_wallet_id_v1`), the wallet is marked
  backed up, and the old files are deleted. A failure leaves the current
  wallet untouched. The screen then shows "Restored N sats" and the Ecash
  screen reopens the wallet.
- Activity history starts empty for the restored wallet (old rows, such as
  pending mints, belonged to the old key).

## Code map

| Path | What |
|---|---|
| `rust/sabi_cashu/` | CDK 0.18.7 wallet wrapper (SQLite), caller-supplied allow-list, per-mint sibling wallets (`for_mint`), mnemonic, offline `decode_token`. See its README. |
| `rust/sabi_cashu_ffi/` | flutter_rust_bridge 2.13.0 API (`src/api/ecash.rs`) + generated glue. |
| `rust_builder/` | Standard FRB v2 cargokit plugin (`sabi_cashu_ffi`); `flutter build` compiles the crate from source. |
| `flutter_rust_bridge.yaml` | Codegen config. |
| `lib/features/cashu/bridge/generated/` | Generated Dart bindings (committed). |
| `lib/features/cashu/domain/` | `EcashMintUrl` (URL rules), `EcashMintInfo` (NUT-06 parsing, sat/bolt11 check), `EcashMintList` (user's mints = allow-list), `EcashMintProfile` (test vs real per URL), `EcashLimits` (cap). |
| `lib/features/cashu/data/` | `CdkCashuWallet` (FFI → `CashuWallet`), seed + wallet-state + mint-list stores, history store, Lightning payer, `HttpEcashMintInfoFetcher`, bootstrap (`CdkEcashWalletOpener`, `CdkEcashWalletRestorer`). `FakeCashuWallet` for tests. |
| `lib/features/cashu/application/ecash_recovery.dart` | Backup flag, word validation and restore (`EcashRecovery`). |
| `lib/features/cashu/application/ecash_service.dart` | `EcashService` interface + implementation (mint list, active mint, add/remove, cap over all mints, mint/melt flows, history, user messages). |
| `lib/features/cashu/presentation/` | Provider and screens (`ecash_mint_screens.dart`: mint list, add a mint, risk copy). |
| `test/cashu/` | Service, mapping and widget tests (no network, no native lib). |

## Building and regenerating

Needs a rustup toolchain ≥ 1.88 (cargokit uses rustup and adds Android
targets) and the Android NDK from `android/app/build.gradle.kts`.

```sh
# after changing rust/sabi_cashu_ffi/src/api/
cargo install flutter_rust_bridge_codegen --version 2.13.0 --locked
flutter_rust_bridge_codegen generate

# Rust tests (the in-process mint tests need protoc and the feature flag)
(cd rust/sabi_cashu && cargo test --all-features)
(cd rust/sabi_cashu_ffi && cargo test)
```

The FRB Dart package, the Rust crate and the codegen must all stay on the
same version (2.13.0, which is also what Breez SDK Spark resolves).

Verified on Linux (2026-12-09, rustup stable 1.100.1, NDK 27.0.12077973):
`flutter build apk --debug --target-platform android-arm64` builds and packages
`libsabi_cashu_ffi.so` (16 KB-aligned LOAD segments). Note that cargokit
still compiles the crate for every Android ABI Gradle asks for (debug builds
also built i686 and x86_64), roughly 1.5 min per ABI from a clean cache.

## iOS

> **iOS has not been built or tested.** There is no Mac in the environment
> this was written in. Everything below is set up in code only and must be
> verified on a Mac before anyone relies on it.

What is in place:

- `rust_builder/ios/sabi_cashu_ffi.podspec`: cargokit script phase builds
  `rust/sabi_cashu_ffi` (crate-type includes `staticlib`) for the Xcode
  platform/archs (`aarch64-apple-ios` for devices, `aarch64-apple-ios-sim`
  and `x86_64-apple-ios` for simulators), lipos them into
  `libsabi_cashu_ffi.a` and links it with `-force_load` (Dart looks the
  symbols up at runtime, nothing else references them). `STRIP_STYLE =
  non-global` keeps the exported symbols in release builds. Deployment
  target 15.0, the same as `ios/Podfile` and the Runner target (raised
  from 13.0, which was below what the Podfile already required).
- With `use_frameworks!` the pod is a dynamic framework; flutter_rust_bridge
  opens `sabi_cashu_ffi.framework/sabi_cashu_ffi` on iOS.
- `cargokit_options.yaml` (repo root): this crate has no precompiled
  binaries, so cargokit always builds it from source with rustup.
- Recovery-words screen protection: `SeedPhraseSecurity.enableSecureScreen`
  now also calls `setSecureScreen` on `com.sabiwallet.app/background` on iOS
  (`AppDelegate.swift`). `SecureScreenShield` covers the app with an opaque
  view while the screen is recorded/mirrored (`UIScreen.isCaptured`) and
  whenever the app is not active (so the app-switcher snapshot is blank).
  iOS cannot block a screenshot of the visible screen; the "secure text
  field layer" trick was not used because it re-parents the whole Flutter
  view for the rest of the session and relies on undocumented behaviour.
  Other platforms: no-op. This also applies to the main wallet's seed
  screens, which use the same call.

Build on a Mac (Xcode with an iOS 15+ SDK, CocoaPods, Flutter, rustup ≥
1.88):

```sh
just ios-rust-targets          # rustup target add aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios
flutter pub get
(cd ios && pod install)
flutter build ios            # device, needs signing
flutter build ios --simulator
```

Code signing: open `ios/Runner.xcworkspace` in Xcode, select the Runner
target → Signing & Capabilities, choose the team and a provisioning
profile for `com.sabi.app` (or pass `--no-codesign` for a build-only
check). Firebase needs `ios/Runner/GoogleService-Info.plist` (see the
`.example`). Things to check on the first real build: the cargokit phase
finds `rustup`, the Rust build succeeds for each arch, the app starts and
the Ecash screen opens (native library loads), and the shield appears in
the app switcher and during screen recording on the backup screen.

## Known gaps

- Restore was only tested with a fake restorer; it has not been run
  against the test mint from the app (the Rust `restore()` is covered by the
  in-process mint tests).
- No automated live test against the test mint (spec A3); tests use fakes
  and an in-process mint. The FakeWallet behaviour above was checked by hand
  with curl.
- Real mints are only tested with fakes (Dart) and in-process CDK mints
  (Rust, incl. two mints sharing one database). No real third-party mint
  was added or used from the app, and the HTTP `/v1/info` fetch was only
  tested with a mock client.
- The private-address check resolves DNS before fetching `/v1/info`, but
  the HTTP client resolves again (DNS rebinding is not fully excluded), and
  CDK's own requests to an added mint are not re-checked.
- The cap counts only mints in the list: ecash at a removed mint is not
  counted (it is also not usable until the mint is added again).
- Restore covers only the mints in the list at the time; mints must be
  re-added before restoring on a new phone.
- English only; no Hausa/Yoruba strings yet.
- Precompiled/signed binaries for the ecash crate are not published; it is
  built from source by cargokit (adds Rust to every app build, and ~10 MB to
  the arm64 APK before compression).
- iOS: set up in code only, **never built or tested** (see "iOS").
- Not yet run on a device or emulator; only the build and the Dart/Rust
  tests are verified.
