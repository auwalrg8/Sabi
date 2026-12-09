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

## Exit criteria for turning the flag on

- Restore-from-seed recovers ecash on a fresh install.
- Balance cap enforced; mint failure states shown clearly to the user.
- Security review of key derivation and token handling signed off.
- Beta tested with real but small amounts by the team.
