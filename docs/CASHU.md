# Ecash (Cashu) beta

Status: **beta, test mint only, off by default.** Plan and history:
[`CASHU_PLAN.md`](CASHU_PLAN.md); product spec: [`SAKO_SPEC.md`](SAKO_SPEC.md).

> **Beta – test mint only, ecash is custodial to the mint.** The mint holds
> the bitcoin behind the ecash; if it disappears the ecash is lost. Tokens are
> bearer money: anyone holding a token string can claim it. The only allowed
> mint is `https://testnut.cashudevkit.org`, whose sats are not real.

## Turning it on

The screen is compiled in only with the beta flag:

```sh
flutter run --dart-define=SABI_ECASH_BETA=true
```

It then appears under **Profile → Wallet → Ecash (beta)**
(`FeatureFlags.ecashBeta`, `lib/config/feature_flags.dart`). With the flag
off, the native library is never loaded and no ecash key is created.

## What it does

| Action | Flow |
|---|---|
| **Add** (mint) | amount → mint quote → the mint's BOLT11 invoice is paid from the main Breez wallet (`BreezSparkService.sendPayment`) → poll quote → mint proofs. If the payment is pending or the mint is slow, the entry stays *pending* and is finished automatically next time the screen opens. |
| **Send** | amount → `cashuB…` token shown as QR, with copy and share. |
| **Receive** | paste or scan a token → shows amount and mint (decoded offline) → claim. Tokens from mints not on the allow-list are shown as unknown and are **not** claimed (spec D6). |
| **Withdraw / pay** | either "To my wallet" (creates an invoice in the Breez wallet for an amount) or "Pay invoice" (paste/scan BOLT11) → melt quote with fee reserve → confirm → melt. |
| Balance + activity | balance, cap, and a persisted list of mint/send/receive/melt with amount, fee, time and status. |

## Rules

- **Mint allow-list:** only `https://testnut.cashudevkit.org`. Enforced in
  Rust (`sabi_cashu::ALLOWED_MINT_URLS`; any other mint → `MintNotAllowed`,
  mapped to `CashuErrorCode.mintNotAllowed`).
- **Key:** a separate 12-word BIP-39 mnemonic generated from OS randomness on
  first use and stored with `flutter_secure_storage`
  (`sabi_ecash_beta_mnemonic_v1`). It is not derived from, and never equal
  to, the main wallet seed (spec A4). It is never logged. There is no backup
  UI for it yet (see gaps).
- **Balance cap:** the spec (D7) leaves the number open, so the beta uses one
  constant, `EcashLimits.betaCapNgn = 20000` (₦20,000, the CASHU_PLAN
  proposal) in `lib/features/cashu/domain/ecash_limits.dart`, converted to
  sats with `RateService.getBtcToNgnRate()`. Minting or receiving that would
  push the balance over it is refused before any money moves.

## Code map

| Path | What |
|---|---|
| `rust/sabi_cashu/` | CDK 0.18.7 wallet wrapper (SQLite), allow-list, mnemonic, offline `decode_token`. See its README. |
| `rust/sabi_cashu_ffi/` | flutter_rust_bridge 2.13.0 API (`src/api/ecash.rs`) + generated glue. |
| `rust_builder/` | Standard FRB v2 cargokit plugin (`sabi_cashu_ffi`); `flutter build` compiles the crate from source. |
| `flutter_rust_bridge.yaml` | Codegen config. |
| `lib/features/cashu/bridge/generated/` | Generated Dart bindings (committed). |
| `lib/features/cashu/data/` | `CdkCashuWallet` (FFI → `CashuWallet`), seed store, history store, Lightning payer, bootstrap. `FakeCashuWallet` for tests. |
| `lib/features/cashu/application/ecash_service.dart` | `EcashService` interface + implementation (cap, allow-list, mint/melt flows, history, user messages). |
| `lib/features/cashu/presentation/` | Provider and screens. |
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
`flutter build apk --debug --target-platform android-arm64
--dart-define=SABI_ECASH_BETA=true` builds and packages
`libsabi_cashu_ffi.so` (16 KB-aligned LOAD segments). Note that cargokit
still compiles the crate for every Android ABI Gradle asks for (debug builds
also built i686 and x86_64), roughly 1.5 min per ABI from a clean cache.

## Known gaps

- No backup/restore UI for the ecash mnemonic (NUT-09 `restore()` exists in
  Rust but is not wired to a screen).
- No live test against the test mint (spec A3); tests use fakes and an
  in-process mint.
- English only; no Hausa/Yoruba strings yet.
- Precompiled/signed binaries for the ecash crate are not published; it is
  built from source by cargokit (adds Rust to every app build, and ~10 MB to
  the arm64 APK before compression).
- iOS build not tried.
- Not yet run on a device or emulator; only the build and the Dart/Rust
  tests are verified.
