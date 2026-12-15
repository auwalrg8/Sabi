# Cashu ecash in Sabi Wallet: plan

Audience: Sabi Wallet contributors. Status: **phase 1 done; phase 2 beta
(CDK via flutter_rust_bridge, behind the flag; test mint by default, user-added
mints since round 4B) implemented,
see [`CASHU.md`](CASHU.md).** Item 4 (derive the seed from the main wallet)
was superseded by SAKO_SPEC A4: the beta uses a separate generated mnemonic.

## Why ecash

Cashu ecash gives small, instant, private payments that work between Sabi
users with no on-chain or Lightning fee for each transfer. It suits small
everyday amounts. Lightning (Breez Spark) remains the main wallet.

Trade-off users must understand: ecash is **custodial to the mint**. The
mint holds the bitcoin, and a mint that disappears takes the ecash with it.
That is why ecash stays a capped, opt-in "beta" balance separate from the
main wallet.

## Phase 1: groundwork (this change)

Everything lives in `lib/features/cashu/`:

| File | Purpose |
|---|---|
| `domain/cashu_wallet.dart` | Abstract `CashuWallet` plus models (`MintQuote`, `MeltQuote`, `MeltResult`, `CashuException`) |
| `data/fake_cashu_wallet.dart` | `FakeCashuWallet`: in-memory, no network; tokens can be spent only once |
| `presentation/providers/cashu_providers.dart` | `cashuWalletProvider`, currently always the fake |
| `presentation/screens/ecash_beta_screen.dart` | Hidden "Ecash (beta)" screen with a "Test mode" banner |

- The screen is reachable from **More** only when `FeatureFlags.ecashBeta`
  (`lib/config/feature_flags.dart`) is on. It is **off** by default and is a
  compile-time constant, so release builds strip the code.
- Enable locally with `flutter run --dart-define=SABI_ECASH_BETA=true`.
- Tests: `test/cashu/`.

`CashuWallet` maps onto the CDK wallet API:

| `CashuWallet` | CDK (`cdk::wallet::Wallet`) | NUT |
|---|---|---|
| `mintQuote` / `checkMintQuote` / `mint` | `mint_quote` / `mint_quote_state` / `mint` | 04 |
| `meltQuote` / `melt` | `melt_quote` / `melt` | 05 |
| `sendToken` | `prepare_send` + `send` | 00, 03 |
| `receiveToken` | `receive` | 00, 03 |
| `balance` | `total_balance` | n/a |

## Phase 2: real ecash with CDK and flutter_rust_bridge

**Approach:** use the [Cashu Development Kit](https://github.com/cashubtc/cdk)
Rust library through `flutter_rust_bridge`. The app already ships a
flutter_rust_bridge plus cargokit toolchain for Breez, so this adds no new
build technology. We considered a pure-Dart Cashu library and rejected it:
CDK is the reference implementation, audited more widely, and keeps crypto
(blind signatures, DLEQ proofs) out of Dart.

Work items:

1. **Rust crate** `rust/sabi_cashu`: a thin wrapper over `cdk` with
   `cdk-sqlite` storage, exposing only what `CashuWallet` needs. The FFI
   surface stays small; no CDK types cross the bridge.
2. **Bridge and build:** generate bindings with flutter_rust_bridge, build
   with cargokit for `arm64-v8a` (and iOS), 16 KB page alignment, and publish
   signed precompiled binaries the way Breez does.
3. **`CdkCashuWallet implements CashuWallet`**, then switch
   `cashuWalletProvider` to it behind the same flag.
4. **Keys:** derive the Cashu seed from the wallet mnemonic with a separate
   derivation path (NUT-13 deterministic secrets), so ecash is restorable
   from the existing backup. Never store a second seed. This needs a
   dedicated security review before merge.
5. **Mint choice:** start with one allow-listed mint and show its URL and
   terms clearly. Enforce a balance cap (proposal: ₦20,000 equivalent) until
   multi-mint support and risk review are done.
6. **Funding paths:** mint by paying the quote's invoice from the Breez
   wallet; melt pays Lightning invoices, including withdrawing back to the
   main wallet.
7. **Recovery:** NUT-09 restore from seed; test it on a fresh install.
8. **Testing:** keep `FakeCashuWallet` for UI and unit tests; add
   integration tests against a local `cdk-mintd` (fake-wallet Lightning
   backend) in CI.
9. **Localization:** English, Hausa and Yoruba strings for the ecash
   screens, with native-speaker review.

## Phase 2 results, week 1

Sako week 1 (`docs/SAKO_SPEC.md` section 12, `docs/SAKO_CLAUDE_CODE_WEEK1.md`),
measured on 15 Dec 2026 on branch `sako/week-1` on a Linux build box
(8 vCPU, 15 GB RAM; Flutter 3.41.9, Dart 3.11.5, JDK 17, NDK 27.0.12077973,
Rust stable 1.100 via rustup). Only measured numbers are given; anything not
measured says so.

Ecash is still **custodial to its mint**: the mint holds the bitcoin, and a
mint that disappears or refuses to redeem takes the ecash with it. Nothing
below changes that.

### cdk-dart was evaluated and is not needed

The week 1 prompt asked to add `cashubtc/cdk-dart` v0.18.7 (and raise the Dart
SDK to `^3.10.0`). It was written before this branch existed. This branch
already has a real wallet: the Rust crate `rust/sabi_cashu` on CDK `=0.18.7`
(`cdk`, `cdk-sqlite`), bridged with flutter_rust_bridge 2.13.0
(`rust/sabi_cashu_ffi`, built by cargokit from `rust_builder/`, Dart bindings
in `lib/features/cashu/bridge/generated`). Same CDK version, no new build
technology, and no Dart SDK raise. So the owner decided not to add cdk-dart,
and steps 1 to 5 of the prompt are covered by existing code (checked):

| Prompt step | Existing code |
|---|---|
| 1. Toolchain | cargokit builds `libsabi_cashu_ffi.so`; `flutter build apk --debug` passes (below) |
| 2. Seed store | `lib/features/cashu/data/ecash_seed_store.dart`: separate 12-word mnemonic in secure storage (`sabi_ecash_beta_mnemonic_v1`), in-memory store for tests, never the Breez mnemonic |
| 3. Mint allow-list | the Rust crate rejects any mint not in the caller's list (`MintNotAllowed`); the app's list is `EcashMintList` (see below) |
| 4. Wallet | `lib/features/cashu/data/cdk_cashu_wallet.dart` (`CdkCashuWallet implements CashuWallet`) |
| 5. Provider | `ecashServiceProvider`; `FakeCashuWallet` stays for tests |

Two things differ from the week 1 prompt and are product decisions already
made on this branch, not week 1 work: the `SABI_ECASH_BETA` flag is gone
(ecash shows for everyone, with a "Show Ecash" setting to hide it), and the
app's mint list is not "test mint only": it has three built-in real mints
(Minibits the default, Kashu, cashu.chat) plus mints the user adds
(`docs/CASHU.md`). Everything **run** in week 1 used only the test mint.

### Live test against the test mint (A3)

`rust/sabi_cashu/tests/live_test_mint.rs`, run with
`SABI_TEST_MINT_URL=https://testnut.cashudevkit.org cargo test --features unlisted-mints --test live_test_mint -- --nocapture`.
Skipped unless the variable is set; refuses any other mint. It uses its own
allow-list containing only the test mint, so the app's list is untouched.
Result: **passed** (about 24 s):

- balance starts at 0 in two fresh wallets (new mnemonics, separate SQLite
  files in a temp dir);
- mint quote of 8000 test sats, marked paid by the mint within the poll
  window, minted;
- send 1, 10, 100, 1000 and 5000 sats, each received in the second wallet,
  except the 1-sat token (below);
- the same token received a second time fails with `tokenAlreadySpent` (in
  the receiving wallet and in the sender);
- melt of a 5-sat test invoice (built with `cdk-fake-wallet`'s
  `create_fake_invoice`): paid; the quote's fee reserve was 1 sat and CDK
  reported `fee_paid` 2 sats (balance 1889 → 1881).
  An invoice from the test mint's own mint quote was tried first; the mint
  answered "Payment failed", so the test does not use it.

Finding: the test mint charges an input fee (`input_fee_ppk` 100, so at
least 1 sat per receive). A 1-sat token **cannot be received** there (nothing
left after the fee), and each receive returned 1 sat less than sent. Real
mints may charge fees too; the app must show the fee and not offer tokens
smaller than it.

### Token sizes (A7)

In `docs/SAKO_SPEC.md` Appendix A. Short version: 1, 2, 3, 6 and 8 proofs for
1, 10, 100, 1000 and 5000 sats; `cashuB` length 238, 386, 538, 994 and 1298
characters without DLEQ, and 382, 674, 970, 1858 and 2450 with DLEQ. CDK
0.18.7 puts DLEQ proofs into sent tokens by default and has no send option to
drop them.

### APK, library size and build time (A5)

`flutter build apk --debug` (no flags). The debug APK contains three ABIs
(`arm64-v8a`, `armeabi-v7a`, `x86_64`) even though `build.gradle.kts` sets
`abiFilters` to `arm64-v8a`; cargokit built the Rust libraries for four
targets (also `i686`, not packaged). The packaged Rust libraries are cargo
**debug**-profile builds, stripped by Gradle, so release-profile sizes
(`opt-level = "s"`, LTO) will differ; not measured.

| | Without ecash: local `main` (`adc276a6`) | This branch (`sako/week-1`) |
|---|---:|---:|
| Debug APK | 127,906,082 bytes | 160,760,252 bytes (`build/app/outputs/flutter-apk/app-debug.apk`) |
| `flutter pub get` (warm pub cache) | 3 s | 6.6 s |
| `flutter build apk --debug` | 78 s | 409 s |

The "without" build ran in a separate worktree (`/workspace/sako-baseline`).
`main` is many commits behind this branch, so the difference is not only
ecash: `main` also has no `libshorguard_dart.so`. The APK grows by 32,854,170
bytes; the two Rust libraries account for 32,340,543 bytes of it compressed
(below). Build times are not like for like: both ran with a warm Gradle cache,
but this branch compiled two Rust crates for four targets from scratch and
`main` compiled no Rust. (The first attempt on this branch failed in CMake
configure because Flutter's global config pointed at an Android SDK with an
incomplete NDK; the build was rerun with `ANDROID_HOME`'s SDK. The 409 s is
the rerun, which still compiled the Rust code from scratch.)

`libsabi_cashu_ffi.so` inside the APK (`unzip -lv`):

| ABI | Uncompressed | Compressed in APK |
|---|---:|---:|
| arm64-v8a | 21,607,152 | 8,511,081 |
| armeabi-v7a | 13,146,396 | 6,744,743 |
| x86_64 | 24,755,200 | 9,482,964 |

For comparison, `libshorguard_dart.so` arm64-v8a is 5,659,688 (2,609,999
compressed) and `libbreez_sdk_spark_flutter.so` arm64-v8a is 14,195,880
(7,774,554 compressed). Native libraries are stored compressed because
`useLegacyPackaging = true`.

Signed release APK size: **TODO: Auwal's release build** (needs the
project's `key.properties`, which was not created).

### 16 KB page alignment (A5)

`readelf -lW` on each library extracted from the debug APK; value is the
LOAD segment alignment:

| Library | arm64-v8a | x86_64 | armeabi-v7a |
|---|---|---|---|
| `libsabi_cashu_ffi.so` (Rust, ecash) | 0x4000 (16 KB) | 0x4000 | 0x1000 (4 KB) |
| `libshorguard_dart.so` (Rust) | 0x4000 | 0x4000 | 0x1000 |
| `libbreez_sdk_spark_flutter.so` (Rust, precompiled by Breez) | 0x4000 | 0x4000 | 0x1000 |
| `libflutter.so` | 0x10000 | 0x10000 | 0x10000 |
| other bundled libs (barhopper, datastore, image/surface util) | 0x4000 | 0x4000 | 0x1000 to 0x4000 |
| `libVkLayer_khronos_validation.so` (debug only) | 0x10000 | n/a | n/a |

Result: **every 64-bit library is 16 KB aligned**, including the ecash
library built here with NDK 27. Only the 32-bit `armeabi-v7a` copies are
4 KB aligned; Android's 16 KB page size requirement concerns 64-bit devices.
This is a debug build; the release build should be checked the same way.
The cdk-dart 4 KB problem in spec section 8.5 does not apply, since cdk-dart is
not used.

### Open items

- **16 KB:** passes on 64-bit in this debug build; re-run `readelf -lW` on
  the signed release APK and test on a 16 KB device or emulator before a Play
  release.
- **Seed derivation review:** the ecash seed is a separate generated
  mnemonic; deriving it from the main wallet seed (old item 4) still needs a
  written security review and is not done.
- **Per-user cap decision:** not set by week 1. The code still carries the
  ₦20,000 proposal from this plan (`EcashLimits.betaCapNgn`) as a
  placeholder; the real number is Auwal's decision (spec open question 4).
- **Real mint allow-list choice:** the built-in real mints were picked on
  this branch; whether they are the right ones for a public beta (track
  record, terms) is still open (spec open question 5).
- **Nigeria legal check** before any real-money beta (spec open question 8).
- **DLEQ by default:** CDK puts DLEQ proofs in sent tokens; Sako v1 needs to
  strip them (or the crate needs an option) to get the smaller sizes.
- **Mint input fees:** tokens at or below the mint's input fee cannot be
  received; the send screen should account for it.

## Exit criteria for turning the flag on

- Restore-from-seed recovers ecash on a fresh install.
- Balance cap enforced; mint failure states shown clearly to the user.
- Security review of key derivation and token handling signed off.
- Beta tested with real but small amounts by the team.
