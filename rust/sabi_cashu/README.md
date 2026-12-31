# sabi_cashu

Rust crate for Sabi Wallet's Cashu ecash feature (epic #72, plan in
[`docs/CASHU_PLAN.md`](../../docs/CASHU_PLAN.md), phase 2 item 1). It is a
thin wrapper over the [Cashu Development Kit](https://github.com/cashubtc/cdk)
(`cdk`) with SQLite storage (`cdk-sqlite`).

The public API mirrors the Dart `CashuWallet` interface
(`lib/features/cashu/domain/cashu_wallet.dart`) one-to-one and uses only plain
Rust types (`String`, `u64`, `bool`, `Option`, and enums/structs of those).
No CDK type crosses the public boundary, so a later flutter_rust_bridge layer
can expose it directly.

> **Custody warning.** A Cashu mint is **custodial** for the ecash it issues.
> The mint holds the bitcoin; ecash is a claim on that mint. If the mint
> disappears, gets hacked, or refuses to redeem, the ecash is lost. Proofs are
> bearer instruments: anyone holding a token string can spend it. This is why
> the plan keeps ecash an opt-in, capped "beta" balance separate from the
> main (non-custodial) wallet.

## Status

Library only (`crate-type = ["rlib"]`). Standalone Cargo project with its own
empty `[workspace]` table; `Cargo.lock` is committed. The app reaches it
through the flutter_rust_bridge crate `rust/sabi_cashu_ffi` (built by
cargokit via `rust_builder/`); see `docs/CASHU.md`.

### Spec alignment

The mint allow-list, cap and seed policy below follow `docs/SAKO_SPEC.md`
(on branch `sako/week-1-spec`, PR #73): D6 (allow-listed mints), D7 (caps
not set), section 12 point 12 "Keys", and acceptance criteria A3/A4. Note that
the spec's A6 plans to replace this crate's flutter_rust_bridge route with
cdk-dart; until that lands, this crate follows the same policies.

## Mint allow-list (caller-supplied)

- `DEFAULT_MINT_URL = "https://testnut.cashudevkit.org"`: the CDK **test**
  mint. Testnut sats are **not real**.
- The allow-list is **supplied by the caller**: the app passes the user's
  list (the test mint plus mints the user added after reviewing them) to
  `SabiCashu::new`, `SabiCashu::from_mnemonic`, `SabiCashu::for_mint` and
  `decode_token`. There is no built-in list; an empty list allows nothing.
- Any mint not in the list is refused with
  `CashuError::MintNotAllowed { mint_url }` before touching storage or the
  network. Comparison trims whitespace and trailing `/` and ignores ASCII
  case. Only `https://` URLs ever match, even if the caller lists an
  `http://` one. `is_mint_allowed(url, list)` exposes the same check;
  `decode_token(token, list)` reports `mint_allowed` against it.
- Cargo feature **`unlisted-mints`** (off by default) adds
  `SabiCashu::new_unlisted` and `SabiCashu::for_mint_unlisted`, which skip
  the allow-list, so the integration tests can talk to local in-process
  mints over plain HTTP. The app must never enable it.

## Several mints

A `SabiCashu` is bound to one mint. `wallet.for_mint(url, list)` returns a
sibling wallet for another mint that shares the **same seed and the same
SQLite database** (CDK keys proofs, quotes and NUT-13 counters by mint and
keyset). Balances, sends, receives, melts and `restore()` are per mint. The
in-process test `two_mints_share_one_seed_and_database` covers two mints in
one file, reopening it, and restoring both into a fresh database.

## Balance cap

**Intentionally undefined.** Spec D7: the per-user ecash cap is Auwal's
decision and must not be hard-coded as a guess. `docs/CASHU_PLAN.md` proposes
N20,000, but the spec overrides it. There is no cap constant or check in this
crate; the app layer enforces the cap once it is decided.

## Pinned versions

| Crate | Version | Notes |
|---|---|---|
| `cdk` | `=0.18.7` | features: `wallet`, `npubcash` (Lightning address at npubx.cash; pulls in `nostr-sdk`). No `mint`, `bip353` |
| `bitcoin` | `0.32` | already in CDK's tree; BIP-32 and HMAC-SHA512 for the BIP-85 ecash phrase |
| `nostr-sdk` | `0.44.1` | no default features; only to bech32-encode the NpubCash npub (same version CDK uses) |
| `cdk-sqlite` | `=0.18.7` | features: `wallet` only |
| `zeroize` | `1` | seed/mnemonic buffers |
| `bip39` | `=2.2.2` | English only, `zeroize` feature (adds `zeroize_derive 1.5.0` to the lock); same version CDK's tree already locks |
| `getrandom` | `=0.2.17` | OS randomness for new mnemonics; already in the lock |
| dev: `cdk` | `=0.18.7` | adds `mint` for the in-process test mint |
| dev: `cdk-fake-wallet` | `=0.18.7` | fake Lightning backend |
| dev: `cdk-axum` | `=0.18.7` | serves the test mint over HTTP |
| dev: `axum`, `tokio` | `0.8`, `1` | test harness |

MSRV is **Rust 1.88** (`rust-version = "1.88"`). The crate uses edition 2024,
which turns on Cargo's MSRV-aware resolver, and a few transitive crates are
held back in `Cargo.lock` because their newest releases need a newer rustc:
`cbor-diag 0.1.12`, `uuid 1.18.1`, `simple_asn1 0.6.3`. If you run
`cargo update`, re-apply those pins (or raise the MSRV). `time` was bumped to
0.3.55 (`cargo update -p time`) to clear the RustSec advisory affecting
`time` < 0.3.47; that release needs rustc 1.88, hence the MSRV. It is a
transitive dependency (via `jsonwebtoken`, which CDK uses for mint auth).

## API

All methods are `async` (Tokio runtime). Amounts are sats (CDK unit `sat`).

| Rust (`SabiCashu`) | Dart (`CashuWallet`) | CDK call | NUT |
|---|---|---|---|
| `from_mnemonic(db_path, mint_url, mnemonic) -> Result<Self>` | (constructor) | BIP-39 seed, then as `new` | 13 |
| `from_mnemonic_default_mint(db_path, mnemonic) -> Result<Self>` | (constructor) | `from_mnemonic` with `DEFAULT_MINT_URL` | 13 |
| `new(db_path, mint_url, seed) -> Result<Self>` | (constructor) | `WalletSqliteDatabase::new`, `WalletBuilder` | 13 |
| `new_unlisted(..)` (feature `unlisted-mints`, tests only) | n/a | as `new`, no allow-list | 13 |
| `mint_url() -> String` | `mintUrl` | n/a | n/a |
| `balance() -> u64` (spendable only) | `balance()` | `total_balance` | n/a |
| `balances() -> Balances` (spendable, pending, reserved) | `balances()` | `total_balance`, `total_pending_balance`, `total_reserved_balance` | n/a |
| `recover() -> RecoveryReport` | `recover()` | `recover_incomplete_sagas` | 07 |
| `mint_quote(amount_sats) -> MintQuote` | `mintQuote` | `mint_quote(BOLT11, ..)` | 04, 23 |
| `check_mint_quote(id) -> MintQuote` | `checkMintQuote` | `check_mint_quote_status` | 04 |
| `mint(quote_id) -> u64` | `mint` | `mint` | 04 |
| `send_token(amount_sats) -> String` (`cashuB...`) | `sendToken` | `prepare_send` + `confirm` | 00, 03 |
| `receive_token(token) -> u64` | `receiveToken` | `receive` | 00, 03 |
| `melt_quote(bolt11) -> MeltQuote` | `meltQuote` | `melt_quote(BOLT11, ..)` | 05, 23 |
| `melt(quote_id) -> MeltResult` (waits up to `MELT_WAIT`, 15 s) | `melt` | `prepare_melt` + `confirm_prefer_async` | 05, 08 |
| `melt_status(quote_id) -> MeltStatus` (`Pending` while CDK holds an unfinished melt saga for it) | `meltStatus` | `check_melt_quote_status` + incomplete sagas | 05 |
| `restore() -> u64` (unspent sats recovered) | (not in Dart yet) | `restore` | 09, 13 |
| `move_all_to(target) -> u64` (all unspent proofs to another seed at the same mint, one swap) | `moveAllTo` | `get_unspent_proofs` + `receive_proofs` + `check_proofs_spent` | 03, 07 |
| `derive_ecash_mnemonic(main) -> BetaMnemonic` (free fn; BIP-85 BIP39 12 words, index 0) | (FFI `deriveEcashMnemonic`) | n/a (BIP-85) | n/a |
| `derive_nostr_secret_hex(ecash) -> hex` (free fn; NIP-06 of the ecash seed = the Lightning address key) | (FFI `deriveNostrSecretHex`) | `derive_npubcash_secret_key_from_seed` | n/a |
| `lightning_address() -> String` (`<npub>@npubx.cash`; npub from the seed, NIP-06 path; offline) | `lightningAddress` | `get_npubcash_keys` | n/a |
| `claim_lightning_address() -> u64` (first call points npubx.cash at this mint and turns on quote locking) | `claimLightningAddress` | `enable_npubcash` + `claim_npubcash_quotes` | 04, 20 |

Return types:

- `MintQuote { id, request, amount_sats, state: Unpaid | Paid | Issued, expiry_unix }`
- `MeltQuote { id, request, amount_sats, fee_reserve_sats, expiry_unix }`
- `MeltResult { paid, amount_sats, fee_paid_sats, preimage: Option<String> }`

Free functions: `generate_beta_mnemonic() -> Result<BetaMnemonic>`,
`is_mint_allowed(url, allowed) -> bool`, `normalise_mint_url(url)`,
`decode_token(token, allowed) -> TokenSummary { amount_sats, mint_url,
mint_allowed }` (offline parse, no proof check; the app uses it to enforce
the balance cap and flag unknown mints before redeeming). Constants:
`DEFAULT_MINT_URL`, `SEED_LEN`, `BETA_MNEMONIC_WORDS`.

`expiry_unix` is Unix seconds (`0` if the mint gave none); Dart's `DateTime`
conversion belongs in the bridge layer.

### Errors

`CashuError` is one of:

- `Wallet { code: CashuErrorCode, message }`, where `CashuErrorCode` matches
  Dart's `CashuErrorCode` (`invalidAmount`, `insufficientBalance`,
  `quoteNotFound`, `quoteNotPaid`, `quoteAlreadyIssued`, `invalidToken`,
  `tokenAlreadySpent`, `invalidInvoice`; `CashuErrorCode::dart_name()` gives
  the Dart name);
- `Network { message }`: no HTTP response, HTTP 5xx, timeouts;
- `MintNotAllowed { mint_url }`: the mint is not in the caller's
  allow-list (Dart maps it to `CashuErrorCode.mintNotAllowed`);
- `Internal { message }`: storage errors, bad configuration (wrong seed
  length, invalid mnemonic, unparsable mint URL), unexpected mint responses.
  Mnemonic errors say *why* (word count, checksum, unknown word) but never
  include the phrase or its words.

The mapping from `cdk::Error` lives in `src/error.rs`. Points worth knowing:

- A token for another mint, or with a unit other than `sat`, is `invalidToken`.
- A pending token (`TokenPending`) is reported as `tokenAlreadySpent`.
- CDK reports "nothing to mint" the same way for an unpaid and an
  already-issued quote. `mint()` then re-checks the quote and returns
  `quoteNotPaid` or `quoteAlreadyIssued`.
- `melt_quote` rejects unparsable and amountless invoices locally, before
  contacting the mint.

## Seed and secrets

- **Seed policy (spec section 12 point 12, A4).** The ecash seed comes from a
  **separate BIP-39 mnemonic generated for the beta** and kept in secure
  storage. It is **never** the main Breez wallet mnemonic.
  **No derivation path from the main wallet seed exists in this crate, by
  design.** Deriving ecash from the main backup (NUT-13, one backup) needs a
  written security review before it is merged (`docs/CASHU_PLAN.md`); this
  supersedes the earlier "derive from the wallet mnemonic" idea.
- `generate_beta_mnemonic()` returns a fresh **12-word English** phrase from
  128 bits of OS randomness (`getrandom`, not a userspace PRNG). The returned
  `BetaMnemonic` wipes the phrase on drop, prints `BetaMnemonic([REDACTED])`
  through `Debug`, has no `Display`, and is read with `expose_phrase()` only
  to store it (or show it to the user for backup).
- `from_mnemonic` accepts **12 or 24** English words (15/18/21 are valid
  BIP-39 but rejected here), checks the BIP-39 checksum, applies Unicode NFKD
  normalisation and tolerates extra whitespace. It is case-sensitive, as the
  wordlist is. The seed is the standard BIP-39 seed with an **empty
  passphrase** (PBKDF2-HMAC-SHA512, 2048 rounds). Verified: every
  mnemonic-to-seed call in the vendored `cdk 0.18.7`, `cashu 0.18.7` and
  `cdk-signatory 0.18.7` sources uses `to_seed_normalized("")` / `to_seed("")`,
  and a unit test checks the standard vector (`abandon … about` →
  `5eb00bbd…`). **Not verified:** the `cdk-ffi` wrapper that cdk-dart's
  `Wallet(mnemonic: …)` uses was not available offline; check that it also
  uses an empty passphrase before relying on cross-implementation restore.
- `new(db_path, mint_url, seed)` still takes a raw **64-byte seed**; it must
  be the seed of the separate beta mnemonic. Prefer `from_mnemonic`.
- Secrets are NUT-13 deterministic, so `restore()` on a fresh database with
  the same seed recovers unspent ecash (tested, see below).
- The seed is held in `Zeroizing` buffers and the parsed `bip39::Mnemonic`
  is zeroized on drop, so both are wiped when the constructor returns (best
  effort: Rust may leave temporary stack copies). The caller's own
  `&str`/`&[u8]` copies are the caller's responsibility. **CDK keeps its own plain `[u8; 64]` copy inside
  `cdk::wallet::Wallet` for the wallet's lifetime and does not zeroize it**;
  that is outside this crate's control.
- CDK's `Wallet` derives `Debug` **including the seed**. `SabiCashu` has a
  hand-written `Debug` that prints only the mint URL and never formats the
  inner wallet. Keep it that way.
- This crate does not log anything. CDK emits `tracing` events (quote ids,
  amounts, mint URLs); no subscriber is installed here. Whoever installs one
  in the app should review CDK's log output before enabling debug level.
- Token strings returned by `send_token` are bearer instruments. Do not log
  or persist them in plain text.
- Library code paths have no `unwrap`/`expect`/`panic!`/indexing
  (`#![deny(clippy::unwrap_used, clippy::expect_used, clippy::panic,
  clippy::indexing_slicing)]`, `#![forbid(unsafe_code)]`).

## Tests

```sh
cd rust/sabi_cashu
cargo test --all-features   # what CI runs
```

Plain `cargo test` runs only the unit tests: the in-process mint tests need
the `unlisted-mints` feature (the local mint is not allow-listed) and are
skipped without it.

`protoc` must be installed (`apt-get install protobuf-compiler`), or point
`PROTOC` at a binary. Only the dev-dependencies need it: CDK's `mint` feature
pulls in `cdk-signatory`, whose build script compiles gRPC protos. The library
build (`cargo build`) does not need it.

What is covered:

- **Unit tests** (`src/lib.rs`, `src/error.rs`, `src/mnemonic.rs`, 28 tests,
  no network): the CDK-error-to-`CashuError` mapping, including mint NUT error
  codes; input validation (seed length, mint URL, zero amounts, empty/garbage
  tokens, garbage invoices, unknown quote ids); `Debug` not printing the seed;
  unreachable mint → `Network`; the allow-list (only the test mint; trailing
  slash/case/whitespace normalisation; `http://`, extra paths and look-alike
  hosts rejected; every constructor returns `MintNotAllowed`); the test mint
  opens without network; mnemonics (BIP-39 vector with empty passphrase, 12
  and 24 words, bad checksum, wrong word counts incl. 15/18/21, unknown and
  upper-case words, error messages not leaking words, generated phrases valid,
  12 words and unique over 32 draws, redacted `Debug`).
- **In-process mint integration tests** (`tests/in_process_mint.rs`,
  13 tests, feature `unlisted-mints`): `SabiCashu::new` refuses the local mint
  with `MintNotAllowed`; the rest use `new_unlisted` against a real
  `cdk::Mint` with the `cdk-fake-wallet` Lightning backend and in-memory
  SQLite, served over HTTP on `127.0.0.1` by `cdk-axum`. The
  wallets are ordinary `SabiCashu` instances using only the public API, over
  real HTTP. They cover:
  - `mint_quote` → wait for `Paid` → `mint`; re-mint → `quoteAlreadyIssued`;
  - minting before the invoice is paid → `quoteNotPaid`, then success once paid;
  - `send_token` (`cashuB` token) → `receive_token` in a second wallet;
  - double spend: a third wallet receiving the same token → `tokenAlreadySpent`;
  - `send_token` over the balance → `insufficientBalance`;
  - `melt_quote` + `melt` of a fake bolt11 invoice (paid, fee ≤ reserve,
    balance reduced by amount + fee); melt over the balance →
    `insufficientBalance` with the balance unchanged;
  - `restore` from the same seed into a fresh database recovers exactly the
    remaining balance, and the restored ecash is spendable; the receiving
    wallet restores too;
  - a token from another mint → `invalidToken`;
  - crash recovery (`recover_*`, on-disk SQLite in a temp dir, wallet
    reopened as after a restart): ecash reserved by a send that was never
    finished comes back; a melt the mint holds pending stays pending while
    the payment routes, then `recover` settles it as paid or returns the
    ecash if it failed; with the mint offline `recover` waits and a later
    run settles it; a melt cut off mid-request settles either way, never
    half-way. A test-only wrapper around the fake backend keeps payments
    pending until the test releases them.
- **Live test-mint check** (`tests/live_test_mint.rs`, 1 test, Sako week 1
  A3/A7): passes without doing anything unless `SABI_TEST_MINT_URL` is set,
  and refuses any URL other than `https://testnut.cashudevkit.org`. Uses
  `from_mnemonic` with a test-only allow-list of just that mint, two fresh
  generated mnemonics and two SQLite files in a temp dir. Covers balance 0 →
  mint quote → poll until paid → mint; send 1/10/100/1000/5000 sats and
  receive each in the second wallet; receiving the same token twice →
  `tokenAlreadySpent`; melt of a 5-sat fake invoice (the mint's fake
  backend pays it). Prints only amounts, proof counts, `cashuB` lengths
  (with and without DLEQ, the latter re-encoded offline through `cdk`) and
  error codes:

  ```sh
  SABI_TEST_MINT_URL=https://testnut.cashudevkit.org \
    cargo test --features unlisted-mints --test live_test_mint -- --nocapture
  ```

What is **not** covered:

- A real Lightning backend or a real (non-test) mint. The fake backend pays
  everything instantly and charges no actual Lightning fee. The public test
  mint is covered only by the env-gated live test above, which CI does not
  run.
- A receive cut off mid-request. CDK's own tests cover that saga; ours
  cover interrupted sends and melts (see `recover_*` in
  `tests/in_process_mint.rs`).
- Mints with input fees (NUT-02 `input_fee_ppk`) in CI: the in-process mint
  charges none. (The public test mint charges 100 ppk; the live test sees it.)
- Quote expiry.
- Persistence across restarts beyond the `recover_*` tests, which reopen an
  on-disk database in a temp dir (the other tests use `:memory:`).
- Concurrency (two operations on the same wallet at once).
- The `Network` mapping is only tested against a closed local port and
  synthetic errors, not real timeouts.

### Against a standalone `cdk-mintd` (optional, not run by CI)

The in-process tests already use the same `cdk` mint code as `cdk-mintd`. To
try the crate against the standalone daemon with its fake-wallet backend,
install `cdk-mintd` at the same version (`cargo install cdk-mintd --version
=0.18.7 --locked`), configure it with `ln_backend = "fakewallet"` following
the example config in the CDK repository for that tag, build with
`--features unlisted-mints`, and point
`SabiCashu::new_unlisted(db_path, "http://127.0.0.1:<port>", seed)` at it
(`new` would refuse a local mint). This path has
**not** been exercised as part of this change.

## Not done yet

- Android (`arm64-v8a`, 16 KB page alignment) and iOS cross builds via
  cargokit, and signed precompiled binaries.
- APK size measurement of the added native library.
- Deriving the ecash seed from the main wallet backup: deliberately not
  implemented; needs a written security review first (spec section 12
  point 12).
- Balance cap: undefined until decided (spec D7); app layer.
- Real (non-test) mints in the allow-list (spec open question 5), and the
  app-side handling of tokens from unknown mints (D6).
- Mapping `CashuError::MintNotAllowed` in the Dart bridge.
- `cargo audit` / `cargo deny` in CI.
