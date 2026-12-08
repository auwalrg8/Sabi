# Sako week 1: Claude Code prompt

How to use: open your local Sabi clone in Claude Code (`C:\Dev\sabi_wallet` or a fresh clone), and paste everything inside the fenced block below as your first message. It is written to be self-contained. Review the diff before you push; nothing here posts, publishes or spends anything.

Written 8 Dec 2026 for week 1 of the Sako plan (proposed 14 to 20 Dec). Background: `docs/SAKO_SPEC.md`. Tracking: issue #72.

````text
You are working in the Sabi Wallet repo (Flutter, open source, non-custodial Bitcoin and Lightning wallet on Breez SDK Spark 0.29.0). Goal for this session: **week 1 of "Sako"**: replace the fake Cashu wallet with a real one built on the official cashubtc/cdk-dart bindings, behind the existing SABI_ECASH_BETA flag, tested against a TEST mint only. You are NOT writing any SMS code this week.

## Read first
- docs/SAKO_SPEC.md (design; read sections 2, 6, 8.5 and 12)
- docs/CASHU_PLAN.md and lib/features/cashu/ (the abstract CashuWallet, FakeCashuWallet, the "Ecash (beta)" screen, cashuWalletProvider)
- lib/config/feature_flags.dart (SABI_ECASH_BETA, compile-time, off by default)
- lib/services/secure_storage.dart (how secrets are stored today)
- test/cashu/
- https://github.com/cashubtc/cdk-dart at tag v0.18.7 (README, hook/build.dart, test/wallet_test.dart) and its generated API file lib/src/generated/cdk_ffi.dart after `flutter pub get` (in the pub cache). That file is the source of truth for exact class and method signatures; do not guess them.

## Hard rules
1. **Never commit keys, seeds, mnemonics, tokens, proofs, API keys, .env files, key.properties, keystores, google-services.json, firebase_options.dart, *.local.dart, service-account JSON, or anything from lib/config/*.local.dart.** These are gitignored; keep it that way. Do not paste secrets into code, tests, docs, commit messages or PR text.
2. **Never log or print** mnemonics, seeds, secrets, proofs, tokens or payment requests. Not in debugPrint, not in exceptions, not in test output. (Printing token LENGTHS and proof COUNTS is fine, and required in step 6.)
3. **Test mint only.** The only allowed mint URL is https://testnut.cashudevkit.org (a test mint: "not real sats"). No mainnet mint, no real funds, no other mint, no mint chosen by the user. Do not set any per-user cap; the cap is a product decision still pending (do not invent a number).
4. The ecash seed is a **separate mnemonic generated for the beta** and stored in secure storage. **Do not use or read the main wallet / Breez mnemonic.** Do not derive from it.
5. Do not touch Breez code, the vercel-api folder, signing config, or CI secrets. Do not add any SMS permission or SMS code. Do not change the app version.
6. SABI_ECASH_BETA must stay `false` by default and the default build must behave as before. Keep FakeCashuWallet and its tests.
7. Work on a new branch from the spec branch: `git fetch origin && git checkout -b sako/week-1-cdk-wallet origin/sako/week-1-spec`. Small commits with clear messages. Open a **draft** PR when done. Do not merge. Do not publish anything. Do not post anywhere.
8. Honest wording only: ecash is custodial to its mint; never write "non-custodial" or "safe" about ecash. Do not invent numbers; report what you measure.

## Steps (do them in order; stop and report if a step is blocked)

### Step 1. Toolchain spike (do this first; report if it fails)
- Confirm `flutter --version` reports Dart >= 3.10 (CI pins Flutter 3.38.3, see .github/workflows/ci.yml). If your local Flutter is older, upgrade it, do not change the CI pin without saying so in the PR.
- In pubspec.yaml: set `environment.sdk` to `^3.10.0` and add under dependencies:
  ```yaml
  cdk:
    git:
      url: https://github.com/cashubtc/cdk-dart
      ref: v0.18.7
  ```
- Run `flutter pub get`. Resolve any dependency conflict with the smallest possible change and list each change in the PR.
- cdk-dart builds with Dart native-assets hooks. If `flutter build apk --debug` (arm64 only, as in android/app/build.gradle.kts) does not bundle `libcdk_ffi_dart.so`, try `flutter config --enable-native-assets` and rerun; record what was needed. If it still fails, STOP and write what failed (full error, Flutter and Dart versions) in docs/CASHU_PLAN.md under "Blocked" and in the PR description.

### Step 2. Seed store
Create `lib/features/cashu/data/cashu_seed_store.dart`: reads or creates a 12-word mnemonic with cdk-dart's `generateMnemonic()` and keeps it in `flutter_secure_storage` under the key `sabi_cashu_beta_mnemonic_v1`. Provide an interface so tests can inject an in-memory store. Never log it. Add a doc comment that this is a beta-only seed, not restorable from the main backup, pending the security review in docs/CASHU_PLAN.md.

### Step 3. Mint allow-list
Create `lib/features/cashu/data/cashu_mint_allowlist.dart` with a const list containing only `https://testnut.cashudevkit.org`, and a check that `CdkCashuWallet` refuses any other URL (throw `CashuException`).

### Step 4. CdkCashuWallet
Create `lib/features/cashu/data/cdk_cashu_wallet.dart`: `class CdkCashuWallet implements CashuWallet` for a single allow-listed mint, unit sat.
- Create the cdk-dart `Wallet` lazily (the provider type must stay synchronous): mint URL, `SatCurrencyUnit()`, the mnemonic from the seed store, an on-disk `SqliteWalletStore` in the app documents directory (path_provider is already a dependency; file name `cashu_beta.sqlite`), default `WalletConfig`. Dispose it when the provider is disposed.
- Map the interface using cdk-dart's real methods (check names/signatures in cdk_ffi.dart): balance -> totalBalance; mintQuote/checkMintQuote/mint; sendToken -> prepareSend then confirm/send, returning the encoded `cashuB` string; receiveToken -> parse with `Token.decode` (reject other mints with a clear error) then `receive`; meltQuote/melt. Return the same value types and throw `CashuException` with the existing `CashuErrorCode`s; map cdk errors without leaking token or proof contents into messages.
- No cap logic, no Lightning-funding wiring to Breez this week (the beta screen's existing flows stay as they are).

### Step 5. Provider
In `lib/features/cashu/presentation/providers/cashu_providers.dart`: return `CdkCashuWallet` when `FeatureFlags.ecashBeta` is true, otherwise (and in tests that override it) `FakeCashuWallet`. Update the beta screen banner text only if needed so it no longer says there is no real mint: it must now say it is connected to a TEST mint with test sats that are not real money, and that ecash is custodial to its mint. Keep the "Test mode" banner.

### Step 6. Tests and token-size measurements
- Keep all existing tests passing (`test/cashu/`).
- Add unit tests for the seed store (in-memory), the allow-list, and error mapping, without network.
- Add `test/cashu/cdk_cashu_wallet_live_test.dart`, skipped unless the environment variable `SABI_TEST_MINT_URL` is set (so CI stays offline). With it set to https://testnut.cashudevkit.org it must prove: balance starts at 0; mint quote -> (the test mint settles automatically; poll with a short timeout) -> mint; send a token and receive it in a second, separate wallet (new in-memory store and new generated mnemonic); the same token cannot be received twice; melt a small test invoice if the test mint allows it, otherwise skip with a reason.
- If native assets cannot load inside `flutter test` on your OS, move the live checks to a plain Dart script `tool/cashu_live_check.dart` that imports only `package:cdk/cdk.dart` and `dart:io`, run it with `dart run`, and say so in the PR.
- **Measure real token sizes**: for amounts 1, 10, 100, 1000 and 5000 sats, print only the proof COUNT and the length of the `cashuB` string (and, if cdk-dart exposes it, with and without DLEQ proofs). Do not print the token. Write the results into Appendix A of docs/SAKO_SPEC.md in this PR. Compare with the synthetic table in section 4.2 and note any difference.

### Step 7. Measurements and docs
Record in docs/CASHU_PLAN.md (new section "Phase 2 results, week 1"), as measured numbers only:
- debug APK size before (main) and after this change, and the size of `libcdk_ffi_dart.so` inside the APK (use `unzip -l`). A signed release size needs the project's key.properties, which you must not create or commit; mark it "TODO: Auwal's release build".
- `flutter pub get` time and a debug build time before and after, on your machine (say which machine).
- The ELF alignment of the packaged library: run `readelf -lW` (or `llvm-readelf`) on `libcdk_ffi_dart.so` extracted from the APK and record the LOAD segment alignment. Known from the spec: the upstream prebuilt library is 4 KB aligned (0x1000), while Google Play requires 16 KB support for apps targeting Android 15+ (updates blocked from 1 Feb 2027). Do not fix it this week; just record the result and the options (build from source with NDK r28 or newer, or ask cdk-dart upstream).
- Update the "Phase 2" plan in docs/CASHU_PLAN.md: it now says cdk-dart (not a flutter_rust_bridge crate). Keep the "ecash is custodial to the mint" honesty text, the exit criteria, and add: the cdk-dart version v0.18.7, the open items (16 KB, seed derivation review, per-user cap decision, mint allow-list choice, Nigeria legal check).

### Step 8. Before you commit: secret scan
Run these and fix anything real:
```bash
git status
# 1. no sensitive file names staged
git diff --cached --name-only | grep -iE '(\.env|key\.properties|\.jks|\.keystore|google-services|firebase_options|\.local\.|service-account|\.sqlite)' || echo "no sensitive filenames staged"
# 2. no private keys, nostr secret keys, API keys or long Cashu tokens in the staged diff
git diff --cached | grep -inE '(nsec1|BEGIN [A-Z ]*PRIVATE KEY|cashuB[A-Za-z0-9_-]{40,}|cashuA[A-Za-z0-9_-]{40,}|creqA[A-Za-z0-9_-]{20,})' || echo "no keys or tokens found"
# 3. no run of 12 or more lowercase words (a possible seed phrase): review any hit by hand
git diff --cached | grep -nE '^\+.*\b([a-z]{3,8} ){11}[a-z]{3,8}\b' || echo "no word runs found"
```
Hits on variable names such as `mnemonic` are fine; real word lists, keys and tokens are not. If anything real was staged, unstage it, rotate nothing yourself (tell the owner), and fix the code.

### Step 9. Verify and open a draft PR
```bash
flutter pub get
dart format --set-exit-if-changed lib test
flutter analyze --no-fatal-infos
flutter test
flutter build apk --debug
```
Then push `sako/week-1-cdk-wallet` and open a **draft** PR against `main` titled "Sako week 1: real Cashu wallet (cdk-dart v0.18.7) behind SABI_ECASH_BETA" that links #72 and #[the spec PR]. In the description list: what changed, the exact commands you ran and their results, the measured numbers (APK size, .so size, ELF alignment, build time, token sizes), anything that failed or was skipped and why, and a "Not done on purpose" list (SMS code, caps, real mint, seed derivation, 16 KB fix).

## Done when
- pubspec has cdk at v0.18.7 and Dart ^3.10.0; analyze and tests pass; the debug APK builds with the flag off and on.
- CdkCashuWallet works against https://testnut.cashudevkit.org (live test or script output shown), FakeCashuWallet unchanged, flag still off by default.
- Seed is a separate generated mnemonic in secure storage; nothing sensitive is committed or logged.
- docs/CASHU_PLAN.md and Appendix A of docs/SAKO_SPEC.md are filled with measured numbers.
- Draft PR open. Stop there and report.
````

## After Claude Code finishes

1. Read the draft PR. Check the measurements section first, especially the 16 KB alignment result.
2. Install the debug APK on a phone with `--dart-define=SABI_ECASH_BETA=true` and try the Ecash (beta) screen against the test mint.
3. Tell the Sabi Wallet bot what happened so it can update Notion (task SABI-15) and plan week 2.
