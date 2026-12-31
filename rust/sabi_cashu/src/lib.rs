//! # sabi_cashu
//!
//! Thin Cashu ecash wallet wrapper over the
//! [Cashu Development Kit](https://github.com/cashubtc/cdk) (`cdk`), with
//! SQLite storage (`cdk-sqlite`), for Sabi Wallet.
//!
//! The public API mirrors the Dart `CashuWallet` interface in
//! `lib/features/cashu/domain/cashu_wallet.dart` one-to-one and uses only
//! plain Rust types, so a later flutter_rust_bridge layer can expose it
//! without leaking CDK types across the FFI boundary.
//!
//! All amounts are in satoshis (CDK unit `sat`).
//!
//! ## Custody warning
//!
//! A Cashu mint is **custodial** for the ecash it issues: the mint holds the
//! bitcoin. If the mint disappears or refuses to redeem, the ecash is lost.
//!
//! ## Mint allow-list
//!
//! Following `docs/SAKO_SPEC.md` (D6, D7, A3), the wallet only opens against
//! a mint the **caller** lists. The app keeps that list (the test mint
//! [`DEFAULT_MINT_URL`] plus mints the user added after reviewing them) and
//! passes it to every constructor, to [`SabiCashu::for_mint`] and to
//! [`decode_token`]. Anything not in the list is rejected with
//! [`CashuError::MintNotAllowed`]; an empty list rejects everything. Only
//! `https://` entries count. The `unlisted-mints` Cargo feature (off by
//! default, for tests only) adds `SabiCashu::new_unlisted` and
//! `SabiCashu::for_mint_unlisted`, which skip the check.
//!
//! ## Several mints, one seed and one database
//!
//! A [`SabiCashu`] is bound to one mint. [`SabiCashu::for_mint`] opens a
//! sibling wallet for another mint that shares the same seed and the same
//! SQLite database (CDK keys proofs and NUT-13 counters by mint and keyset,
//! so the mints stay separate). Each mint's balance is its own.
//!
//! ## Balance cap
//!
//! There is intentionally **no** balance cap here. The spec (D7) leaves the
//! per-user cap undefined until Auwal decides it; the app layer enforces it
//! once set. Do not add a guessed value to this crate.
//!
//! ## Secrets
//!
//! The ecash seed is a BIP-39 mnemonic kept in secure storage. New wallets
//! derive it one-way from the main wallet phrase with BIP-85
//! ([`derive_ecash_mnemonic`]; review in `docs/ONE_RECOVERY_PHRASE.md`), so
//! the main phrase is the only backup. Wallets made before that keep their
//! separate random phrase ([`generate_beta_mnemonic`]) until the app moves
//! their ecash. The main seed itself never reaches CDK. Proof secrets are derived
//! deterministically from the seed (NUT-13), so [`SabiCashu::restore`]
//! (NUT-09) can recover ecash into a fresh database.
//!
//! Nothing in this crate logs. No type here prints the seed, mnemonic,
//! proofs, secrets or tokens through `Debug` or `Display`.

#![forbid(unsafe_code)]
#![deny(
    missing_docs,
    clippy::unwrap_used,
    clippy::expect_used,
    clippy::panic,
    clippy::indexing_slicing
)]

mod derive;
mod error;
mod mnemonic;
mod types;

use std::collections::HashMap;
use std::fmt;
use std::future::IntoFuture;
use std::str::FromStr;
use std::sync::Arc;

use cdk::Amount;
use cdk::mint_url::MintUrl;
use cdk::nuts::{CurrencyUnit, MeltQuoteState, MintQuoteState as CdkMintQuoteState, PaymentMethod};
use cdk::wallet::{MeltOutcome, ReceiveOptions, SendOptions, Wallet, WalletBuilder};
use cdk_sqlite::WalletSqliteDatabase;
use zeroize::Zeroizing;

pub use derive::{ECASH_BIP85_INDEX, derive_ecash_mnemonic, derive_nostr_secret_hex};
pub use error::{CashuError, CashuErrorCode};
pub use mnemonic::{BETA_MNEMONIC_WORDS, BetaMnemonic, generate_beta_mnemonic};
pub use types::{
    Balances, MeltQuote, MeltResult, MeltState, MeltStatus, MintQuote, MintQuoteState,
    RecoveryReport, TokenSummary,
};

use error::{Op, map_cdk_error};

/// Required seed length in bytes (BIP-39 seed size; what CDK expects).
pub const SEED_LEN: usize = 64;

/// Default mint: the CDK **test** mint. Its sats are not real.
///
/// Week 1 of `docs/SAKO_SPEC.md` uses only this mint. Third-party mints for a
/// real beta are not chosen yet (spec open question 5).
pub const DEFAULT_MINT_URL: &str = "https://testnut.cashudevkit.org";

/// NpubCash server behind the wallet's Lightning address.
pub const NPUBCASH_URL: &str = "https://npubx.cash";

/// Domain of the wallet's Lightning address (`<npub>@npubx.cash`).
pub const NPUBCASH_DOMAIN: &str = "npubx.cash";

/// Normalise a mint URL for allow-list comparison: trim whitespace and
/// trailing `/`, ignore ASCII case.
pub fn normalise_mint_url(url: &str) -> String {
    url.trim().trim_end_matches('/').to_ascii_lowercase()
}

/// Whether `mint_url` is in the caller-supplied `allowed_mints` (after
/// [`normalise_mint_url`] on both sides). Entries that are not `https://`
/// never match, so a plain-HTTP mint can't be allowed by mistake.
pub fn is_mint_allowed<S: AsRef<str>>(mint_url: &str, allowed_mints: &[S]) -> bool {
    let wanted = normalise_mint_url(mint_url);
    if wanted.is_empty() || !wanted.starts_with("https://") {
        return false;
    }
    allowed_mints
        .iter()
        .any(|allowed| normalise_mint_url(allowed.as_ref()) == wanted)
}

/// Read an encoded token (`cashuA...` / `cashuB...`) offline: its claimed
/// amount and issuing mint. Does not contact the mint and does not verify the
/// proofs. Used by the app to enforce the balance cap and to warn about
/// unknown mints before redeeming.
///
/// `mint_allowed` is checked against the caller's `allowed_mints` (the same
/// list the wallet constructors take).
///
/// Fails with `invalidToken` for unparsable tokens and for units other than
/// `sat`.
pub fn decode_token<S: AsRef<str>>(
    token: &str,
    allowed_mints: &[S],
) -> Result<TokenSummary, CashuError> {
    let invalid = |msg: &str| CashuError::wallet(CashuErrorCode::InvalidToken, msg);
    let token = token.trim();
    if token.is_empty() {
        return Err(invalid("token is empty"));
    }
    let parsed = cdk::nuts::Token::from_str(token)
        .map_err(|_| invalid("token is not a valid Cashu token"))?;
    match parsed.unit() {
        None | Some(CurrencyUnit::Sat) => {}
        Some(_) => return Err(invalid("token unit is not sat")),
    }
    let amount = parsed
        .value()
        .map_err(|_| invalid("token amount is invalid"))?;
    let mint_url = parsed
        .mint_url()
        .map_err(|_| invalid("token has no single mint"))?
        .to_string();
    let mint_allowed = is_mint_allowed(&mint_url, allowed_mints);
    Ok(TokenSummary {
        amount_sats: u64::from(amount),
        mint_url,
        mint_allowed,
    })
}

/// A Cashu wallet bound to a single mint, unit `sat`.
///
/// Mirrors Dart `CashuWallet`. Every method is `async` and needs a Tokio
/// runtime.
pub struct SabiCashu {
    wallet: Wallet,
    mint_url: String,
    // Shared with sibling wallets from `for_mint`.
    db: Arc<WalletSqliteDatabase>,
    // Kept to open sibling wallets; wiped on drop. Never formatted.
    seed: Zeroizing<[u8; SEED_LEN]>,
}

// Deliberately hand-written: `cdk::wallet::Wallet`'s derived `Debug` includes
// its seed, so it must never be formatted.
impl fmt::Debug for SabiCashu {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("SabiCashu")
            .field("mint_url", &self.mint_url)
            .finish_non_exhaustive()
    }
}

/// How long [`SabiCashu::melt`] waits for a payment the mint is still
/// routing before it returns `paid: false` and leaves it to `recover`.
pub const MELT_WAIT: std::time::Duration = std::time::Duration::from_secs(15);

impl SabiCashu {
    /// Open (or create) a wallet stored in the SQLite file at `db_path` for
    /// the mint at `mint_url`, with the seed of the separate beta mnemonic.
    ///
    /// This is the constructor the app should use: `mnemonic` is the phrase
    /// from [`generate_beta_mnemonic`], kept in secure storage. It must
    /// **not** be the main Breez wallet mnemonic. It must be a valid English
    /// BIP-39 phrase of 12 or 24 words; the seed is the standard BIP-39 seed
    /// with an empty passphrase, as CDK derives it.
    ///
    /// Fails with [`CashuError::MintNotAllowed`] if `mint_url` is not in
    /// `allowed_mints`. This does not contact the mint.
    pub async fn from_mnemonic<S: AsRef<str>>(
        db_path: &str,
        mint_url: &str,
        mnemonic: &str,
        allowed_mints: &[S],
    ) -> Result<Self, CashuError> {
        require_allowed_mint(mint_url, allowed_mints)?;
        let seed = mnemonic::seed_from_mnemonic(mnemonic)?;
        Self::open(db_path, mint_url, seed.as_slice()).await
    }

    /// [`SabiCashu::from_mnemonic`] against [`DEFAULT_MINT_URL`] (the test
    /// mint), with an allow-list of just that mint.
    pub async fn from_mnemonic_default_mint(
        db_path: &str,
        mnemonic: &str,
    ) -> Result<Self, CashuError> {
        Self::from_mnemonic(db_path, DEFAULT_MINT_URL, mnemonic, &[DEFAULT_MINT_URL]).await
    }

    /// Open (or create) a wallet from a raw 64-byte seed.
    ///
    /// The seed must be the BIP-39 seed of the **separate beta mnemonic**
    /// (prefer [`SabiCashu::from_mnemonic`]); never pass the main Breez
    /// wallet seed or anything derived from it. `seed` must be exactly
    /// [`SEED_LEN`] (64) bytes. It is copied into a buffer that is zeroized
    /// when this call returns; CDK keeps its own copy inside the wallet for
    /// the wallet's lifetime (CDK does not zeroize it).
    ///
    /// Fails with [`CashuError::MintNotAllowed`] if `mint_url` is not in
    /// `allowed_mints`. This does not contact the mint.
    pub async fn new<S: AsRef<str>>(
        db_path: &str,
        mint_url: &str,
        seed: &[u8],
        allowed_mints: &[S],
    ) -> Result<Self, CashuError> {
        require_allowed_mint(mint_url, allowed_mints)?;
        Self::open(db_path, mint_url, seed).await
    }

    /// A wallet for another mint that shares this wallet's seed and SQLite
    /// database. Proofs, quotes and NUT-13 counters are kept per mint by
    /// CDK, so balances stay separate.
    ///
    /// Fails with [`CashuError::MintNotAllowed`] if `mint_url` is not in
    /// `allowed_mints`. This does not contact the mint.
    pub fn for_mint<S: AsRef<str>>(
        &self,
        mint_url: &str,
        allowed_mints: &[S],
    ) -> Result<Self, CashuError> {
        require_allowed_mint(mint_url, allowed_mints)?;
        self.sibling(mint_url)
    }

    /// Like [`SabiCashu::for_mint`] but **skips the mint allow-list**. Only
    /// with the test-only `unlisted-mints` feature.
    #[cfg(feature = "unlisted-mints")]
    pub fn for_mint_unlisted(&self, mint_url: &str) -> Result<Self, CashuError> {
        self.sibling(mint_url)
    }

    fn sibling(&self, mint_url: &str) -> Result<Self, CashuError> {
        Self::build(self.db.clone(), mint_url, &self.seed)
    }

    /// Like [`SabiCashu::new`] but **skips the mint allow-list**.
    ///
    /// Only compiled with the `unlisted-mints` feature (off by default), which
    /// exists so the integration tests can use a local in-process mint. The
    /// app must never enable it.
    #[cfg(feature = "unlisted-mints")]
    pub async fn new_unlisted(
        db_path: &str,
        mint_url: &str,
        seed: &[u8],
    ) -> Result<Self, CashuError> {
        Self::open(db_path, mint_url, seed).await
    }

    /// Open the wallet without the allow-list check.
    async fn open(db_path: &str, mint_url: &str, seed: &[u8]) -> Result<Self, CashuError> {
        if seed.len() != SEED_LEN {
            return Err(CashuError::internal(format!(
                "seed must be {SEED_LEN} bytes, got {}",
                seed.len()
            )));
        }
        let mut seed_buf: Zeroizing<[u8; SEED_LEN]> = Zeroizing::new([0u8; SEED_LEN]);
        seed_buf.copy_from_slice(seed);

        let db = WalletSqliteDatabase::new(db_path)
            .await
            .map_err(|e| CashuError::internal(format!("opening wallet database: {e}")))?;
        Self::build(Arc::new(db), mint_url, &seed_buf)
    }

    fn build(
        db: Arc<WalletSqliteDatabase>,
        mint_url: &str,
        seed: &Zeroizing<[u8; SEED_LEN]>,
    ) -> Result<Self, CashuError> {
        let url = MintUrl::from_str(mint_url.trim())
            .map_err(|e| CashuError::internal(format!("invalid mint url: {e}")))?;

        let wallet = WalletBuilder::new()
            .mint_url(url.clone())
            .unit(CurrencyUnit::Sat)
            .localstore(db.clone())
            .seed(**seed)
            .build()
            .map_err(|e| map_cdk_error(e, Op::Open))?;

        Ok(Self {
            wallet,
            mint_url: url.to_string(),
            db,
            seed: Zeroizing::new(**seed),
        })
    }

    /// URL of the mint this wallet uses (normalized by CDK).
    pub fn mint_url(&self) -> String {
        self.mint_url.clone()
    }

    /// Spendable ecash balance in sats. Reads local storage only.
    pub async fn balance(&self) -> Result<u64, CashuError> {
        let amount = self
            .wallet
            .total_balance()
            .await
            .map_err(|e| map_cdk_error(e, Op::Balance))?;
        Ok(u64::from(amount))
    }

    /// Spendable, pending and reserved ecash at this mint. Reads local
    /// storage only. Pending and reserved ecash is not counted by
    /// [`SabiCashu::balance`]; it belongs to an unfinished operation (see
    /// [`SabiCashu::recover`]).
    pub async fn balances(&self) -> Result<Balances, CashuError> {
        let map = |e| map_cdk_error(e, Op::Balance);
        let spendable = self.wallet.total_balance().await.map_err(map)?;
        let pending = self.wallet.total_pending_balance().await.map_err(map)?;
        let reserved = self.wallet.total_reserved_balance().await.map_err(map)?;
        Ok(Balances {
            spendable_sats: u64::from(spendable),
            pending_sats: u64::from(pending),
            reserved_sats: u64::from(reserved),
        })
    }

    /// Finish or roll back operations (swap, send, receive, melt) that were
    /// interrupted by a crash or a lost connection, so their ecash is not
    /// left stuck as reserved or pending. CDK requires this after opening a
    /// wallet (`Wallet::recover_incomplete_sagas`).
    ///
    /// Needs the mint: run it in the background after opening, never on the
    /// path that opens the wallet, and not at the same time as another
    /// operation on this mint. Operations it cannot settle yet (mint
    /// unreachable, payment still pending) are counted as `skipped` and are
    /// retried by the next call. Only this wallet's mint is covered; call it
    /// on each mint's wallet.
    pub async fn recover(&self) -> Result<RecoveryReport, CashuError> {
        let r = self
            .wallet
            .recover_incomplete_sagas()
            .await
            .map_err(|e| map_cdk_error(e, Op::Recover))?;
        let n = |v: usize| u32::try_from(v).unwrap_or(u32::MAX);
        Ok(RecoveryReport {
            recovered: n(r.recovered),
            compensated: n(r.compensated),
            skipped: n(r.skipped),
            failed: n(r.failed),
        })
    }

    /// State of melt quote `quote_id` (one this wallet created). If a melt
    /// for it was interrupted, CDK tries to settle it first; otherwise it
    /// asks the mint. Fails with `quoteNotFound` for an unknown quote.
    ///
    /// While CDK still holds an unfinished melt for the quote (its ecash is
    /// pending, neither spent nor returned), this reports `Pending`, whatever
    /// the wallet's stored copy of the quote says: that copy can still read
    /// "unpaid" for a payment the mint is routing.
    pub async fn melt_status(&self, quote_id: &str) -> Result<MeltStatus, CashuError> {
        let quote_id = require_quote_id(quote_id)?;
        let quote = self
            .wallet
            .check_melt_quote_status(quote_id)
            .await
            .map_err(|e| map_cdk_error(e, Op::Melt))?;
        let mut state = match quote.state {
            MeltQuoteState::Unpaid => MeltState::Unpaid,
            MeltQuoteState::Pending => MeltState::Pending,
            MeltQuoteState::Paid => MeltState::Paid,
            MeltQuoteState::Failed => MeltState::Failed,
            MeltQuoteState::Unknown => MeltState::Unknown,
        };
        if state != MeltState::Paid && self.has_unfinished_melt(quote_id).await? {
            state = MeltState::Pending;
        }
        Ok(MeltStatus {
            state,
            amount_sats: u64::from(quote.amount),
            preimage: quote.payment_proof,
        })
    }

    /// Whether CDK still has an unfinished melt saga for `quote_id`.
    async fn has_unfinished_melt(&self, quote_id: &str) -> Result<bool, CashuError> {
        let sagas = self
            .wallet
            .localstore
            .get_incomplete_sagas()
            .await
            .map_err(|e| map_cdk_error(cdk::Error::Database(e), Op::Melt))?;
        Ok(sagas.iter().any(|saga| {
            saga.kind == cdk::wallet::types::OperationKind::Melt
                && saga.quote_id.as_deref() == Some(quote_id)
                && saga.mint_url == self.wallet.mint_url
        }))
    }

    /// Ask the mint for a Lightning invoice that, once paid, funds
    /// `amount_sats` of ecash (NUT-04, bolt11).
    pub async fn mint_quote(&self, amount_sats: u64) -> Result<MintQuote, CashuError> {
        require_positive(amount_sats)?;
        let quote = self
            .wallet
            .mint_quote(
                PaymentMethod::BOLT11,
                Some(Amount::from(amount_sats)),
                None,
                None,
            )
            .await
            .map_err(|e| map_cdk_error(e, Op::MintQuote))?;
        Ok(convert_mint_quote(&quote, amount_sats))
    }

    /// Current state of a mint quote this wallet created. Contacts the mint.
    pub async fn check_mint_quote(&self, quote_id: &str) -> Result<MintQuote, CashuError> {
        let quote_id = require_quote_id(quote_id)?;
        let quote = self
            .wallet
            .check_mint_quote_status(quote_id)
            .await
            .map_err(|e| map_cdk_error(e, Op::CheckMintQuote))?;
        let fallback = quote.amount.map(u64::from).unwrap_or(0);
        Ok(convert_mint_quote(&quote, fallback))
    }

    /// Mint ecash for a paid quote. Returns the amount minted in sats.
    pub async fn mint(&self, quote_id: &str) -> Result<u64, CashuError> {
        let quote_id = require_quote_id(quote_id)?;
        let proofs = match self.wallet.mint(quote_id, Default::default(), None).await {
            Ok(proofs) => proofs,
            Err(e) => return Err(self.mint_error(e, quote_id).await),
        };
        sum_proofs(proofs.iter().map(|p| p.amount))
    }

    async fn mint_error(&self, err: cdk::Error, quote_id: &str) -> CashuError {
        // CDK reports "nothing mintable" as `AmountUndefined` for both an
        // unpaid and an already-issued quote; ask the quote which it is.
        if !matches!(err, cdk::Error::AmountUndefined) {
            return map_cdk_error(err, Op::Mint);
        }
        match self.wallet.check_mint_quote_status(quote_id).await {
            Ok(q) => match q.state {
                CdkMintQuoteState::Issued => CashuError::wallet(
                    CashuErrorCode::QuoteAlreadyIssued,
                    "ecash for this quote was already issued",
                ),
                CdkMintQuoteState::Unpaid => CashuError::wallet(
                    CashuErrorCode::QuoteNotPaid,
                    "the quote's invoice has not been paid",
                ),
                CdkMintQuoteState::Paid => {
                    CashuError::internal("quote is paid but nothing is mintable")
                }
            },
            Err(e) => map_cdk_error(e, Op::Mint),
        }
    }

    /// Create an encoded token (`cashuB...`, NUT-00 V4) worth `amount_sats`
    /// to give to someone else. The amount leaves this wallet's balance.
    ///
    /// The returned string is a bearer instrument: whoever holds it can
    /// redeem it. Do not log it.
    pub async fn send_token(&self, amount_sats: u64) -> Result<String, CashuError> {
        require_positive(amount_sats)?;
        let prepared = self
            .wallet
            .prepare_send(Amount::from(amount_sats), SendOptions::default())
            .await
            .map_err(|e| map_cdk_error(e, Op::Send))?;
        let token = prepared
            .confirm(None)
            .await
            .map_err(|e| map_cdk_error(e, Op::Send))?;
        Ok(token.to_string())
    }

    /// **Prototype (Sako week 4).** Like [`SabiCashu::send_token`], but the
    /// token is P2PK-locked (NUT-11) to the receiver's public key, so only
    /// the holder of the matching secret key can redeem it, even if the SMS
    /// text is copied on the way. Exposed to Dart as
    /// `EcashWallet.sendTokenLocked` for the Sako beta send screen; see
    /// docs/SAKO_SEALING.md.
    ///
    /// `receiver_pubkey_hex` is a compressed secp256k1 key (66 hex chars).
    pub async fn send_token_locked(
        &self,
        amount_sats: u64,
        receiver_pubkey_hex: &str,
    ) -> Result<String, CashuError> {
        require_positive(amount_sats)?;
        let pubkey = cdk::nuts::PublicKey::from_str(receiver_pubkey_hex.trim()).map_err(|_| {
            CashuError::wallet(CashuErrorCode::InvalidToken, "invalid receiver public key")
        })?;
        let options = SendOptions {
            conditions: Some(cdk::nuts::SpendingConditions::new_p2pk(pubkey, None)),
            ..SendOptions::default()
        };
        let prepared = self
            .wallet
            .prepare_send(Amount::from(amount_sats), options)
            .await
            .map_err(|e| map_cdk_error(e, Op::Send))?;
        let token = prepared
            .confirm(None)
            .await
            .map_err(|e| map_cdk_error(e, Op::Send))?;
        Ok(token.to_string())
    }

    /// **Prototype (Sako week 4).** Claims a P2PK-locked token with the
    /// receiver's secret key (64 hex chars). The key is only used to sign;
    /// never log it.
    pub async fn receive_token_with_key(
        &self,
        token: &str,
        secret_key_hex: &str,
    ) -> Result<u64, CashuError> {
        let token = token.trim();
        if token.is_empty() {
            return Err(CashuError::wallet(
                CashuErrorCode::InvalidToken,
                "token is empty",
            ));
        }
        let key = cdk::nuts::SecretKey::from_str(secret_key_hex.trim()).map_err(|_| {
            CashuError::wallet(CashuErrorCode::InvalidToken, "invalid receiver secret key")
        })?;
        let options = ReceiveOptions {
            p2pk_signing_keys: vec![key],
            ..ReceiveOptions::default()
        };
        let amount = self
            .wallet
            .receive(token, options)
            .await
            .map_err(|e| map_cdk_error(e, Op::Receive))?;
        Ok(u64::from(amount))
    }

    /// Claim an encoded token into this wallet (swaps the proofs with the
    /// mint). Returns the amount received in sats, after any mint fees.
    pub async fn receive_token(&self, token: &str) -> Result<u64, CashuError> {
        let token = token.trim();
        if token.is_empty() {
            return Err(CashuError::wallet(
                CashuErrorCode::InvalidToken,
                "token is empty",
            ));
        }
        let amount = self
            .wallet
            .receive(token, ReceiveOptions::default())
            .await
            .map_err(|e| map_cdk_error(e, Op::Receive))?;
        Ok(u64::from(amount))
    }

    /// Ask the mint what paying `bolt11_invoice` with ecash would cost
    /// (NUT-05). Amountless invoices are rejected.
    pub async fn melt_quote(&self, bolt11_invoice: &str) -> Result<MeltQuote, CashuError> {
        let invoice = bolt11_invoice.trim();
        let parsed = cdk::Bolt11Invoice::from_str(invoice).map_err(|e| {
            CashuError::wallet(
                CashuErrorCode::InvalidInvoice,
                format!("invalid bolt11: {e}"),
            )
        })?;
        if parsed.amount_milli_satoshis().is_none() {
            return Err(CashuError::wallet(
                CashuErrorCode::InvalidInvoice,
                "amountless invoices are not supported",
            ));
        }
        let quote = self
            .wallet
            .melt_quote(PaymentMethod::BOLT11, invoice, None, None)
            .await
            .map_err(|e| map_cdk_error(e, Op::MeltQuote))?;
        Ok(MeltQuote {
            id: quote.id.clone(),
            request: quote.request.clone(),
            amount_sats: u64::from(quote.amount),
            fee_reserve_sats: u64::from(quote.fee_reserve),
            expiry_unix: quote.expiry,
        })
    }

    /// Pay the Lightning invoice behind melt quote `quote_id` with ecash.
    ///
    /// Asks the mint to answer at once (NUT-05 `Prefer: respond-async`)
    /// instead of holding the request open while the payment routes, then
    /// waits up to [`MELT_WAIT`] for the final state. If the payment is still
    /// in flight after that, returns `paid: false` and the ecash stays
    /// pending; nothing keeps waiting on it. Call
    /// [`SabiCashu::melt_status`] for this quote, or [`SabiCashu::recover`],
    /// later to settle it. If the app is killed or loses its connection
    /// during the melt, `recover` finishes or rolls it back on the next start.
    pub async fn melt(&self, quote_id: &str) -> Result<MeltResult, CashuError> {
        let quote_id = require_quote_id(quote_id)?;
        let prepared = self
            .wallet
            .prepare_melt(quote_id, HashMap::new())
            .await
            .map_err(|e| map_cdk_error(e, Op::Melt))?;
        let amount_sats = u64::from(prepared.quote().amount);
        let outcome = prepared
            .confirm_prefer_async()
            .await
            .map_err(|e| map_cdk_error(e, Op::Melt))?;
        match outcome {
            MeltOutcome::Paid(finalized) => Ok(MeltResult {
                paid: finalized.state() == MeltQuoteState::Paid,
                amount_sats: u64::from(finalized.amount()),
                fee_paid_sats: u64::from(finalized.fee_paid()),
                preimage: finalized.payment_proof().map(str::to_owned),
            }),
            MeltOutcome::Pending(pending) => {
                match tokio::time::timeout(MELT_WAIT, pending.into_future()).await {
                    Ok(finalized) => {
                        let finalized = finalized.map_err(|e| map_cdk_error(e, Op::Melt))?;
                        Ok(MeltResult {
                            paid: finalized.state() == MeltQuoteState::Paid,
                            amount_sats: u64::from(finalized.amount()),
                            fee_paid_sats: u64::from(finalized.fee_paid()),
                            preimage: finalized.payment_proof().map(str::to_owned),
                        })
                    }
                    // Giving up the wait keeps the melt's saga in the
                    // database, which `melt_status` and `recover` pick up.
                    Err(_) => Ok(MeltResult {
                        paid: false,
                        amount_sats,
                        fee_paid_sats: 0,
                        preimage: None,
                    }),
                }
            }
        }
    }

    /// Recover ecash from the mint using the seed (NUT-09 restore over NUT-13
    /// deterministic secrets). Returns the unspent sats found, which are
    /// added to the local balance.
    ///
    /// Safe to call on a wallet already in use: proofs it already stores are
    /// left alone, but they are still counted in the returned total (CDK
    /// reports scan totals).
    pub async fn restore(&self) -> Result<u64, CashuError> {
        let restored = self
            .wallet
            .restore()
            .await
            .map_err(|e| map_cdk_error(e, Op::Restore))?;
        Ok(u64::from(restored.unspent))
    }

    /// Move all spendable ecash at this mint into `target`: a wallet for the
    /// same mint with another seed (the old random ecash phrase moving to the
    /// one derived from the main phrase). One swap at the mint; returns the
    /// sats `target` received after the mint's fee (0 when there was
    /// nothing).
    ///
    /// The moved proofs are then marked spent here. If a previous attempt
    /// already swapped them at the mint (crash between the swap and saving),
    /// this cleans them up and returns 0; `target.restore()` recovers what
    /// the swap issued, from its seed.
    pub async fn move_all_to(&self, target: &SabiCashu) -> Result<u64, CashuError> {
        if normalise_mint_url(&self.mint_url) != normalise_mint_url(&target.mint_url) {
            return Err(CashuError::internal(
                "move_all_to needs a wallet for the same mint",
            ));
        }
        let proofs = self
            .wallet
            .get_unspent_proofs()
            .await
            .map_err(|e| map_cdk_error(e, Op::Send))?;
        if proofs.is_empty() {
            return Ok(0);
        }
        let received = target
            .wallet
            .receive_proofs(proofs.clone(), ReceiveOptions::default(), None, None)
            .await;
        // Whatever happened, sync the moved proofs' state with the mint.
        let _ = self.wallet.check_proofs_spent(proofs).await;
        match received {
            Ok(amount) => Ok(u64::from(amount)),
            Err(cdk::Error::TokenAlreadySpent) => Ok(0),
            Err(e) => Err(map_cdk_error(e, Op::Receive)),
        }
    }

    /// The wallet's Lightning address, `<npub>@npubx.cash`.
    ///
    /// The npub belongs to a key CDK derives from the ecash seed (NIP-06
    /// path `m/44'/1237'/0'/0/0`), so the same recovery words always give
    /// the same address, on every mint. It is not the user's social Nostr
    /// key. Pure computation: does not contact anything.
    pub fn lightning_address(&self) -> Result<String, CashuError> {
        use nostr_sdk::ToBech32;
        let keys = self
            .wallet
            .get_npubcash_keys()
            .map_err(|e| map_cdk_error(e, Op::LightningAddress))?;
        let npub = keys
            .public_key()
            .to_bech32()
            .map_err(|e| CashuError::internal(format!("encoding npub: {e}")))?;
        Ok(format!("{npub}@{NPUBCASH_DOMAIN}"))
    }

    /// Mint the ecash paid to the Lightning address into this wallet and
    /// return the sats added (0 when nothing was waiting).
    ///
    /// The first call on a wallet object signs in to [`NPUBCASH_URL`], tells
    /// it to issue future payments at **this wallet's mint**, and turns on
    /// NUT-20 quote locking, so only this seed can mint them. That fails
    /// (`Network`) when the server is unreachable or the mint does not
    /// support NUT-20; call again later. Payments are held by npubx.cash and
    /// the mint until claimed: custodial.
    pub async fn claim_lightning_address(&self) -> Result<u64, CashuError> {
        if !self.wallet.is_npubcash_enabled().await {
            self.wallet
                .enable_npubcash(NPUBCASH_URL.to_owned())
                .await
                .map_err(|e| map_cdk_error(e, Op::LightningAddress))?;
        }
        let minted = self
            .wallet
            .claim_npubcash_quotes()
            .await
            .map_err(|e| map_cdk_error(e, Op::LightningAddress))?;
        Ok(u64::from(minted))
    }
}

fn require_allowed_mint<S: AsRef<str>>(
    mint_url: &str,
    allowed_mints: &[S],
) -> Result<(), CashuError> {
    if is_mint_allowed(mint_url, allowed_mints) {
        return Ok(());
    }
    Err(CashuError::MintNotAllowed {
        mint_url: mint_url.trim().to_owned(),
    })
}

fn require_positive(amount_sats: u64) -> Result<(), CashuError> {
    if amount_sats == 0 {
        return Err(CashuError::wallet(
            CashuErrorCode::InvalidAmount,
            "amount must be greater than zero",
        ));
    }
    Ok(())
}

fn require_quote_id(quote_id: &str) -> Result<&str, CashuError> {
    let quote_id = quote_id.trim();
    if quote_id.is_empty() {
        return Err(CashuError::wallet(
            CashuErrorCode::QuoteNotFound,
            "quote id is empty",
        ));
    }
    Ok(quote_id)
}

fn sum_proofs(mut amounts: impl Iterator<Item = Amount>) -> Result<u64, CashuError> {
    amounts.try_fold(0u64, |acc, a| {
        acc.checked_add(u64::from(a))
            .ok_or_else(|| CashuError::internal("amount overflow"))
    })
}

fn convert_mint_quote(quote: &cdk::wallet::MintQuote, fallback_amount: u64) -> MintQuote {
    MintQuote {
        id: quote.id.clone(),
        request: quote.request.clone(),
        amount_sats: quote.amount.map(u64::from).unwrap_or(fallback_amount),
        state: match quote.state {
            CdkMintQuoteState::Unpaid => MintQuoteState::Unpaid,
            CdkMintQuoteState::Paid => MintQuoteState::Paid,
            CdkMintQuoteState::Issued => MintQuoteState::Issued,
        },
        expiry_unix: quote.expiry,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // Hand-built V3 token (2 + 8 sats) for the test mint. The proofs are not
    // real; decode_token only parses.
    const TEST_TOKEN_10: &str = "cashuAeyJ0b2tlbiI6W3sibWludCI6Imh0dHBzOi8vdGVzdG51dC5jYXNodWRldmtpdC5vcmciLCJwcm9vZnMiOlt7ImFtb3VudCI6MiwiaWQiOiIwMDlhMWYyOTMyNTNlNDFlIiwic2VjcmV0IjoiNDA3OTE1YmMyMTJiZTYxYTc3ZTNlNmQyYWViNGM3Mjc5ODBiZGE1MWNkMDZhNmFmYzI5ZTI4NjE3NjhhNzgzNyIsIkMiOiIwMjc5YmU2NjdlZjlkY2JiYWM1NWEwNjI5NWNlODcwYjA3MDI5YmZjZGIyZGNlMjhkOTU5ZjI4MTViMTZmODE3OTgifSx7ImFtb3VudCI6OCwiaWQiOiIwMDlhMWYyOTMyNTNlNDFlIiwic2VjcmV0IjoiZmUxNTEwOTMxNGU2MWQ3NzU2YjBmOGVlMGYyM2E2MjRhY2FhM2Y0ZTA0MmY2MTQzM2M3MjhjNzA1N2I5MzFiZSIsIkMiOiIwMjc5YmU2NjdlZjlkY2JiYWM1NWEwNjI5NWNlODcwYjA3MDI5YmZjZGIyZGNlMjhkOTU5ZjI4MTViMTZmODE3OTgifV19XSwidW5pdCI6InNhdCJ9";
    // Same token with unit "usd".
    const TEST_TOKEN_USD: &str = "cashuAeyJ0b2tlbiI6W3sibWludCI6Imh0dHBzOi8vdGVzdG51dC5jYXNodWRldmtpdC5vcmciLCJwcm9vZnMiOlt7ImFtb3VudCI6MiwiaWQiOiIwMDlhMWYyOTMyNTNlNDFlIiwic2VjcmV0IjoiNDA3OTE1YmMyMTJiZTYxYTc3ZTNlNmQyYWViNGM3Mjc5ODBiZGE1MWNkMDZhNmFmYzI5ZTI4NjE3NjhhNzgzNyIsIkMiOiIwMjc5YmU2NjdlZjlkY2JiYWM1NWEwNjI5NWNlODcwYjA3MDI5YmZjZGIyZGNlMjhkOTU5ZjI4MTViMTZmODE3OTgifSx7ImFtb3VudCI6OCwiaWQiOiIwMDlhMWYyOTMyNTNlNDFlIiwic2VjcmV0IjoiZmUxNTEwOTMxNGU2MWQ3NzU2YjBmOGVlMGYyM2E2MjRhY2FhM2Y0ZTA0MmY2MTQzM2M3MjhjNzA1N2I5MzFiZSIsIkMiOiIwMjc5YmU2NjdlZjlkY2JiYWM1NWEwNjI5NWNlODcwYjA3MDI5YmZjZGIyZGNlMjhkOTU5ZjI4MTViMTZmODE3OTgifV19XSwidW5pdCI6InVzZCJ9";

    #[test]
    fn decode_token_reads_amount_and_mint_offline() {
        let s = decode_token(&format!("  {TEST_TOKEN_10}\n"), TESTNUT_ONLY);
        assert_eq!(
            s,
            Ok(TokenSummary {
                amount_sats: 10,
                mint_url: "https://testnut.cashudevkit.org".to_owned(),
                mint_allowed: true,
            })
        );
    }

    #[test]
    fn decode_token_rejects_garbage_and_non_sat_units() {
        for t in ["", "  ", "hello", "cashuBnotbase64!!", TEST_TOKEN_USD] {
            assert_eq!(
                decode_token(t, TESTNUT_ONLY).err().and_then(|e| e.code()),
                Some(CashuErrorCode::InvalidToken),
                "{t}"
            );
        }
    }

    const SEED: [u8; SEED_LEN] = [7u8; SEED_LEN];
    // Nothing listens here; tests below must fail before touching the network
    // or fail with a network error.
    const DEAD_MINT: &str = "http://127.0.0.1:9";

    const ABANDON_12: &str = "abandon abandon abandon abandon abandon abandon \
                              abandon abandon abandon abandon abandon about";

    // The dead local mint is not allow-listed, so these unit tests go
    // through the private `open` (no allow-list check).
    async fn wallet() -> SabiCashu {
        match SabiCashu::open(":memory:", DEAD_MINT, &SEED).await {
            Ok(w) => w,
            Err(e) => unreachable!("opening in-memory wallet failed: {e}"),
        }
    }

    fn rejected_url(err: Option<CashuError>) -> Option<String> {
        match err {
            Some(CashuError::MintNotAllowed { mint_url }) => Some(mint_url),
            _ => None,
        }
    }

    const TESTNUT_ONLY: &[&str] = &[DEFAULT_MINT_URL];
    const USER_MINT: &str = "https://mint.example.com/Bitcoin";
    const NONE: &[&str] = &[];

    #[test]
    fn default_mint_is_the_test_mint() {
        assert_eq!(DEFAULT_MINT_URL, "https://testnut.cashudevkit.org");
    }

    #[test]
    fn decode_token_uses_the_caller_allow_list() {
        let allowed = |list: &[&str]| {
            decode_token(TEST_TOKEN_10, list)
                .map(|s| s.mint_allowed)
                .ok()
        };
        assert_eq!(allowed(TESTNUT_ONLY), Some(true));
        assert_eq!(allowed(NONE), Some(false));
        assert_eq!(allowed(&[USER_MINT]), Some(false));
        assert_eq!(
            allowed(&[USER_MINT, "https://testnut.cashudevkit.org/"]),
            Some(true)
        );
    }

    #[test]
    fn allow_list_normalises_slash_case_and_whitespace() {
        for url in [
            "https://testnut.cashudevkit.org",
            "https://testnut.cashudevkit.org/",
            "https://testnut.cashudevkit.org//",
            "HTTPS://TestNut.CashuDevKit.org/",
            "  https://testnut.cashudevkit.org \n",
        ] {
            assert!(is_mint_allowed(url, TESTNUT_ONLY), "{url:?}");
        }
        for url in [
            "",
            "http://testnut.cashudevkit.org",
            "https://testnut.cashudevkit.org.evil.com",
            "https://testnut.cashudevkit.org/extra",
            "https://evil.com/https://testnut.cashudevkit.org",
            USER_MINT,
            DEAD_MINT,
        ] {
            assert!(!is_mint_allowed(url, TESTNUT_ONLY), "{url:?}");
        }
    }

    #[test]
    fn allow_list_is_supplied_by_the_caller() {
        // Nothing is allowed by default, not even the test mint.
        assert!(!is_mint_allowed(DEFAULT_MINT_URL, NONE));
        let list = vec![DEFAULT_MINT_URL.to_owned(), USER_MINT.to_owned()];
        assert!(is_mint_allowed(USER_MINT, &list));
        assert!(is_mint_allowed("https://MINT.example.com/bitcoin/", &list));
        assert!(is_mint_allowed(DEFAULT_MINT_URL, &list));
        assert!(!is_mint_allowed("https://mint.example.com", &list));
        assert!(!is_mint_allowed("https://other.example.com", &list));
    }

    #[test]
    fn plain_http_entries_never_match() {
        assert!(!is_mint_allowed(DEAD_MINT, &[DEAD_MINT]));
        assert!(!is_mint_allowed(
            "http://mint.example.com",
            &["http://mint.example.com"]
        ));
    }

    #[tokio::test]
    async fn lightning_address_is_the_seed_npub_at_npubx_cash() {
        use nostr_sdk::ToBech32;
        let w = wallet().await;
        let address = match w.lightning_address() {
            Ok(a) => a,
            Err(e) => unreachable!("lightning_address failed: {e}"),
        };
        // Independent derivation: CDK's NIP-06 NpubCash key from the seed.
        let secret = match cdk::wallet::derive_npubcash_secret_key_from_seed(&SEED) {
            Ok(k) => k,
            Err(e) => unreachable!("derive failed: {e}"),
        };
        let keys = match nostr_sdk::SecretKey::from_slice(&secret.to_secret_bytes()) {
            Ok(k) => nostr_sdk::Keys::new(k),
            Err(e) => unreachable!("nostr key failed: {e}"),
        };
        let npub = keys.public_key().to_bech32().unwrap_or_default();
        assert!(npub.starts_with("npub1"), "{npub}");
        assert_eq!(address, format!("{npub}@npubx.cash"));

        // Same seed, other mint: same address. Other seed: different.
        let sibling = match w.sibling(USER_MINT) {
            Ok(s) => s,
            Err(e) => unreachable!("sibling failed: {e}"),
        };
        assert_eq!(sibling.lightning_address().ok(), Some(address.clone()));
        let other = match SabiCashu::open(":memory:", DEAD_MINT, &[9u8; SEED_LEN]).await {
            Ok(o) => o,
            Err(e) => unreachable!("open failed: {e}"),
        };
        assert_ne!(other.lightning_address().ok(), Some(address));
    }

    #[tokio::test]
    async fn constructors_reject_unlisted_mints() {
        let url = " https://mint.example.com/ ";
        let err = SabiCashu::new(":memory:", url, &SEED, TESTNUT_ONLY)
            .await
            .err();
        assert_eq!(
            rejected_url(err).as_deref(),
            Some("https://mint.example.com/")
        );
        let err = SabiCashu::new(":memory:", DEAD_MINT, &SEED, &[DEAD_MINT])
            .await
            .err();
        assert_eq!(rejected_url(err).as_deref(), Some(DEAD_MINT));
        let err = SabiCashu::from_mnemonic(":memory:", url, ABANDON_12, TESTNUT_ONLY)
            .await
            .err();
        assert!(rejected_url(err).is_some());
        let err = SabiCashu::new(":memory:", DEFAULT_MINT_URL, &SEED, NONE)
            .await
            .err();
        assert!(rejected_url(err).is_some());
        let err = SabiCashu::new(":memory:", "not a url", &SEED, TESTNUT_ONLY)
            .await
            .err();
        assert!(rejected_url(err).is_some());
    }

    #[tokio::test]
    async fn constructors_accept_a_user_added_mint_without_network() {
        let list = [DEFAULT_MINT_URL, USER_MINT];
        let w = SabiCashu::from_mnemonic(":memory:", USER_MINT, ABANDON_12, &list).await;
        assert!(w.is_ok(), "{:?}", w.err());
    }

    #[tokio::test]
    #[allow(clippy::expect_used)]
    async fn for_mint_checks_the_allow_list_and_keeps_balances_apart() {
        let list = [DEFAULT_MINT_URL, USER_MINT];
        let base = SabiCashu::new(":memory:", DEFAULT_MINT_URL, &SEED, &list)
            .await
            .expect("open");
        let other = base.for_mint(USER_MINT, &list).expect("sibling");
        assert_eq!(other.mint_url(), "https://mint.example.com/Bitcoin");
        assert_eq!(base.mint_url(), "https://testnut.cashudevkit.org");
        assert_eq!(other.balance().await.ok(), Some(0));
        assert_eq!(base.balance().await.ok(), Some(0));
        assert!(Arc::ptr_eq(&base.db, &other.db), "shares the database");

        let err = base.for_mint("https://evil.example.com", &list).err();
        assert_eq!(
            rejected_url(err).as_deref(),
            Some("https://evil.example.com")
        );
        let err = base.for_mint(USER_MINT, TESTNUT_ONLY).err();
        assert!(rejected_url(err).is_some());
        let err = base.for_mint(DEFAULT_MINT_URL, NONE).err();
        assert!(rejected_url(err).is_some());
    }

    #[tokio::test]
    async fn constructors_accept_the_test_mint_without_network() {
        let w = SabiCashu::new(
            ":memory:",
            "https://TESTNUT.cashudevkit.org/",
            &SEED,
            TESTNUT_ONLY,
        )
        .await;
        assert!(w.is_ok(), "{:?}", w.err());
        let w = SabiCashu::from_mnemonic_default_mint(":memory:", ABANDON_12).await;
        assert!(w.is_ok(), "{:?}", w.err());
        let w =
            SabiCashu::from_mnemonic(":memory:", DEFAULT_MINT_URL, ABANDON_12, TESTNUT_ONLY).await;
        assert!(w.is_ok(), "{:?}", w.err());
    }

    #[tokio::test]
    async fn from_mnemonic_rejects_invalid_phrases() {
        let bad_checksum = ABANDON_12.replace("about", "abandon");
        for phrase in ["", "abandon", bad_checksum.as_str()] {
            let err = SabiCashu::from_mnemonic_default_mint(":memory:", phrase)
                .await
                .err();
            assert!(
                matches!(err, Some(CashuError::Internal { .. })),
                "{phrase:?}"
            );
        }
    }

    #[tokio::test]
    async fn rejects_wrong_seed_length() {
        for len in [0usize, 32, 63, 65] {
            let seed = vec![1u8; len];
            let err = SabiCashu::new(":memory:", DEFAULT_MINT_URL, &seed, TESTNUT_ONLY)
                .await
                .err();
            let is_internal = matches!(err, Some(CashuError::Internal { .. }));
            assert!(is_internal, "len {len}");
        }
    }

    #[tokio::test]
    async fn rejects_invalid_mint_url() {
        let err = SabiCashu::open(":memory:", "not a url", &SEED).await.err();
        assert!(matches!(err, Some(CashuError::Internal { .. })));
    }

    #[tokio::test]
    async fn debug_does_not_print_seed() {
        let w = wallet().await;
        let dbg = format!("{w:?}");
        assert!(dbg.contains("127.0.0.1:9"));
        assert!(!dbg.contains("seed"));
        assert!(!dbg.contains("7, 7, 7"));
    }

    #[tokio::test]
    async fn new_wallet_has_zero_balance_without_network() {
        let w = wallet().await;
        assert_eq!(w.balance().await.ok(), Some(0));
        assert_eq!(w.mint_url(), "http://127.0.0.1:9");
    }

    #[tokio::test]
    async fn zero_amounts_are_invalid() {
        let w = wallet().await;
        assert_eq!(
            w.mint_quote(0).await.err().and_then(|e| e.code()),
            Some(CashuErrorCode::InvalidAmount)
        );
        assert_eq!(
            w.send_token(0).await.err().and_then(|e| e.code()),
            Some(CashuErrorCode::InvalidAmount)
        );
    }

    #[tokio::test]
    async fn send_with_empty_wallet_is_insufficient_balance() {
        let w = wallet().await;
        // Fails locally (no proofs) or, if CDK refreshes keysets first, with
        // a network error against the dead mint. Either way, no token.
        let err = w.send_token(10).await.err();
        let code = err.as_ref().and_then(CashuError::code);
        let insufficient = code == Some(CashuErrorCode::InsufficientBalance);
        let network = matches!(err, Some(CashuError::Network { .. }));
        assert!(insufficient || network, "{err:?}");
    }

    #[tokio::test]
    async fn malformed_tokens_are_invalid() {
        let w = wallet().await;
        for token in ["", "   ", "cashuBnotbase64!!", "hello"] {
            assert_eq!(
                w.receive_token(token).await.err().and_then(|e| e.code()),
                Some(CashuErrorCode::InvalidToken),
                "{token:?}"
            );
        }
    }

    #[tokio::test]
    async fn malformed_invoices_are_invalid() {
        let w = wallet().await;
        for inv in ["", "lnbc1notaninvoice", "hello"] {
            assert_eq!(
                w.melt_quote(inv).await.err().and_then(|e| e.code()),
                Some(CashuErrorCode::InvalidInvoice),
                "{inv:?}"
            );
        }
    }

    #[tokio::test]
    async fn unknown_quotes_are_not_found() {
        let w = wallet().await;
        for id in ["", "does-not-exist"] {
            assert_eq!(
                w.check_mint_quote(id).await.err().and_then(|e| e.code()),
                Some(CashuErrorCode::QuoteNotFound),
                "check {id:?}"
            );
            assert_eq!(
                w.mint(id).await.err().and_then(|e| e.code()),
                Some(CashuErrorCode::QuoteNotFound),
                "mint {id:?}"
            );
            assert_eq!(
                w.melt(id).await.err().and_then(|e| e.code()),
                Some(CashuErrorCode::QuoteNotFound),
                "melt {id:?}"
            );
        }
    }

    #[tokio::test]
    async fn unreachable_mint_is_network_error() {
        let w = wallet().await;
        let err = w.mint_quote(100).await.err();
        let is_network = matches!(err, Some(CashuError::Network { .. }));
        assert!(is_network, "{err:?}");
    }
}
