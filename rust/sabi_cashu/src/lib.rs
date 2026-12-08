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
//! ## Secrets
//!
//! The caller supplies a 64-byte seed. This crate does **not** decide how
//! that seed is derived from the wallet mnemonic; the derivation path needs a
//! separate security review (see `docs/CASHU_PLAN.md`). Proof secrets are
//! derived deterministically from the seed (NUT-13), so [`SabiCashu::restore`]
//! (NUT-09) can recover ecash into a fresh database.
//!
//! Nothing in this crate logs. No type here prints the seed, proofs, secrets
//! or tokens through `Debug` or `Display`.

#![forbid(unsafe_code)]
#![deny(
    missing_docs,
    clippy::unwrap_used,
    clippy::expect_used,
    clippy::panic,
    clippy::indexing_slicing
)]

mod error;
mod types;

use std::collections::HashMap;
use std::fmt;
use std::str::FromStr;
use std::sync::Arc;

use cdk::Amount;
use cdk::mint_url::MintUrl;
use cdk::nuts::{CurrencyUnit, MeltQuoteState, MintQuoteState as CdkMintQuoteState, PaymentMethod};
use cdk::wallet::{ReceiveOptions, SendOptions, Wallet, WalletBuilder};
use cdk_sqlite::WalletSqliteDatabase;
use zeroize::Zeroizing;

pub use error::{CashuError, CashuErrorCode};
pub use types::{MeltQuote, MeltResult, MintQuote, MintQuoteState};

use error::{Op, map_cdk_error};

/// Required seed length in bytes (BIP-39 seed size; what CDK expects).
pub const SEED_LEN: usize = 64;

/// A Cashu wallet bound to a single mint, unit `sat`.
///
/// Mirrors Dart `CashuWallet`. Every method is `async` and needs a Tokio
/// runtime.
pub struct SabiCashu {
    wallet: Wallet,
    mint_url: String,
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

impl SabiCashu {
    /// Open (or create) a wallet stored in the SQLite file at `db_path` for
    /// the mint at `mint_url`.
    ///
    /// `seed` must be exactly [`SEED_LEN`] (64) bytes. It is copied into a
    /// buffer that is zeroized when this call returns; CDK keeps its own copy
    /// inside the wallet for the wallet's lifetime (CDK does not zeroize it).
    ///
    /// This does not contact the mint.
    pub async fn new(db_path: &str, mint_url: &str, seed: &[u8]) -> Result<Self, CashuError> {
        if seed.len() != SEED_LEN {
            return Err(CashuError::internal(format!(
                "seed must be {SEED_LEN} bytes, got {}",
                seed.len()
            )));
        }
        let mut seed_buf: Zeroizing<[u8; SEED_LEN]> = Zeroizing::new([0u8; SEED_LEN]);
        seed_buf.copy_from_slice(seed);

        let url = MintUrl::from_str(mint_url.trim())
            .map_err(|e| CashuError::internal(format!("invalid mint url: {e}")))?;

        let db = WalletSqliteDatabase::new(db_path)
            .await
            .map_err(|e| CashuError::internal(format!("opening wallet database: {e}")))?;

        let wallet = WalletBuilder::new()
            .mint_url(url.clone())
            .unit(CurrencyUnit::Sat)
            .localstore(Arc::new(db))
            .seed(*seed_buf)
            .build()
            .map_err(|e| map_cdk_error(e, Op::Open))?;

        Ok(Self {
            wallet,
            mint_url: url.to_string(),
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
    /// Waits for the mint to report a final state. If the payment is still
    /// pending at the mint, returns `paid: false`; CDK keeps the proofs
    /// reserved and reconciles the outcome later.
    pub async fn melt(&self, quote_id: &str) -> Result<MeltResult, CashuError> {
        let quote_id = require_quote_id(quote_id)?;
        let prepared = self
            .wallet
            .prepare_melt(quote_id, HashMap::new())
            .await
            .map_err(|e| map_cdk_error(e, Op::Melt))?;
        let finalized = prepared
            .confirm()
            .await
            .map_err(|e| map_cdk_error(e, Op::Melt))?;
        Ok(MeltResult {
            paid: finalized.state() == MeltQuoteState::Paid,
            amount_sats: u64::from(finalized.amount()),
            fee_paid_sats: u64::from(finalized.fee_paid()),
            preimage: finalized.payment_proof().map(str::to_owned),
        })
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

    const SEED: [u8; SEED_LEN] = [7u8; SEED_LEN];
    // Nothing listens here; tests below must fail before touching the network
    // or fail with a network error.
    const DEAD_MINT: &str = "http://127.0.0.1:9";

    async fn wallet() -> SabiCashu {
        match SabiCashu::new(":memory:", DEAD_MINT, &SEED).await {
            Ok(w) => w,
            Err(e) => unreachable!("opening in-memory wallet failed: {e}"),
        }
    }

    #[tokio::test]
    async fn rejects_wrong_seed_length() {
        for len in [0usize, 32, 63, 65] {
            let seed = vec![1u8; len];
            let err = SabiCashu::new(":memory:", DEAD_MINT, &seed).await.err();
            let is_internal = matches!(err, Some(CashuError::Internal { .. }));
            assert!(is_internal, "len {len}");
        }
    }

    #[tokio::test]
    async fn rejects_invalid_mint_url() {
        let err = SabiCashu::new(":memory:", "not a url", &SEED).await.err();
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
