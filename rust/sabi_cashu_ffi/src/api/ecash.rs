//! FFI surface for the ecash beta. Every item here is exposed to Dart by
//! flutter_rust_bridge (`lib/features/cashu/bridge/`). Only plain types cross
//! the boundary; the CDK wallet stays an opaque handle.
//!
//! Secrets: the mnemonic is passed in from Dart secure storage, used once to
//! derive the seed and then wiped (`Zeroizing`). Nothing here logs.

use flutter_rust_bridge::frb;
use sabi_cashu::{CashuError, SabiCashu};
use zeroize::Zeroizing;

/// Error thrown to Dart. `code` is one of the Dart `CashuErrorCode` names
/// (`invalidAmount`, `insufficientBalance`, ...) or `mintNotAllowed`,
/// `network`, `internal`. `message` never contains secrets or tokens.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EcashError {
    pub code: String,
    pub message: String,
}

impl From<CashuError> for EcashError {
    fn from(e: CashuError) -> Self {
        let message = e.to_string();
        let code = match &e {
            CashuError::Wallet { code, .. } => code.dart_name(),
            CashuError::Network { .. } => "network",
            CashuError::MintNotAllowed { .. } => "mintNotAllowed",
            CashuError::Internal { .. } => "internal",
        };
        EcashError {
            code: code.to_string(),
            message,
        }
    }
}

/// Mirrors `sabi_cashu::MintQuoteState`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EcashMintQuoteState {
    Unpaid,
    Paid,
    Issued,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EcashMintQuote {
    pub id: String,
    /// BOLT11 invoice to pay.
    pub request: String,
    pub amount_sats: u64,
    pub state: EcashMintQuoteState,
    /// Unix seconds, 0 if none.
    pub expiry_unix: u64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EcashMeltQuote {
    pub id: String,
    pub request: String,
    pub amount_sats: u64,
    pub fee_reserve_sats: u64,
    pub expiry_unix: u64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EcashMeltResult {
    pub paid: bool,
    pub amount_sats: u64,
    pub fee_paid_sats: u64,
    pub preimage: Option<String>,
}

impl From<sabi_cashu::MintQuote> for EcashMintQuote {
    fn from(q: sabi_cashu::MintQuote) -> Self {
        EcashMintQuote {
            id: q.id,
            request: q.request,
            amount_sats: q.amount_sats,
            state: match q.state {
                sabi_cashu::MintQuoteState::Unpaid => EcashMintQuoteState::Unpaid,
                sabi_cashu::MintQuoteState::Paid => EcashMintQuoteState::Paid,
                sabi_cashu::MintQuoteState::Issued => EcashMintQuoteState::Issued,
            },
            expiry_unix: q.expiry_unix,
        }
    }
}

impl From<sabi_cashu::MeltQuote> for EcashMeltQuote {
    fn from(q: sabi_cashu::MeltQuote) -> Self {
        EcashMeltQuote {
            id: q.id,
            request: q.request,
            amount_sats: q.amount_sats,
            fee_reserve_sats: q.fee_reserve_sats,
            expiry_unix: q.expiry_unix,
        }
    }
}

impl From<sabi_cashu::MeltResult> for EcashMeltResult {
    fn from(r: sabi_cashu::MeltResult) -> Self {
        EcashMeltResult {
            paid: r.paid,
            amount_sats: r.amount_sats,
            fee_paid_sats: r.fee_paid_sats,
            preimage: r.preimage,
        }
    }
}

/// The only mint the beta may use (`https://testnut.cashudevkit.org`).
#[frb(sync)]
pub fn default_mint_url() -> String {
    sabi_cashu::DEFAULT_MINT_URL.to_string()
}

/// Same check the wallet constructor applies.
#[frb(sync)]
pub fn is_mint_allowed(mint_url: String) -> bool {
    sabi_cashu::is_mint_allowed(&mint_url)
}

/// A fresh 12-word English BIP-39 phrase from OS randomness, for the
/// separate ecash seed. The caller must put it straight into secure storage.
#[frb(sync)]
pub fn generate_mnemonic() -> Result<String, EcashError> {
    let m = sabi_cashu::generate_beta_mnemonic()?;
    Ok(m.expose_phrase().to_string())
}

/// What a token claims, read offline (no mint contact, proofs unverified).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EcashTokenSummary {
    pub amount_sats: u64,
    pub mint_url: String,
    /// False for mints outside the allow-list: do not auto-claim (spec D6).
    pub mint_allowed: bool,
}

/// Decode a `cashuA`/`cashuB` token offline. Throws `invalidToken` for
/// garbage or non-sat tokens.
#[frb(sync)]
pub fn decode_token(token: String) -> Result<EcashTokenSummary, EcashError> {
    let s = sabi_cashu::decode_token(&token)?;
    Ok(EcashTokenSummary {
        amount_sats: s.amount_sats,
        mint_url: s.mint_url,
        mint_allowed: s.mint_allowed,
    })
}

/// Opaque handle to a `SabiCashu` wallet.
#[frb(opaque)]
pub struct EcashWallet {
    inner: SabiCashu,
}

impl EcashWallet {
    /// Open (or create) the wallet in the SQLite file `db_path`. Refuses any
    /// mint outside the allow-list with code `mintNotAllowed`.
    pub async fn open(
        db_path: String,
        mint_url: String,
        mnemonic: String,
    ) -> Result<EcashWallet, EcashError> {
        let mnemonic = Zeroizing::new(mnemonic);
        let inner = SabiCashu::from_mnemonic(&db_path, &mint_url, mnemonic.as_str()).await?;
        Ok(EcashWallet { inner })
    }

    #[frb(sync, getter)]
    pub fn mint_url(&self) -> String {
        self.inner.mint_url()
    }

    pub async fn balance(&self) -> Result<u64, EcashError> {
        Ok(self.inner.balance().await?)
    }

    pub async fn mint_quote(&self, amount_sats: u64) -> Result<EcashMintQuote, EcashError> {
        Ok(self.inner.mint_quote(amount_sats).await?.into())
    }

    pub async fn check_mint_quote(&self, quote_id: String) -> Result<EcashMintQuote, EcashError> {
        Ok(self.inner.check_mint_quote(&quote_id).await?.into())
    }

    pub async fn mint(&self, quote_id: String) -> Result<u64, EcashError> {
        Ok(self.inner.mint(&quote_id).await?)
    }

    pub async fn send_token(&self, amount_sats: u64) -> Result<String, EcashError> {
        Ok(self.inner.send_token(amount_sats).await?)
    }

    pub async fn receive_token(&self, token: String) -> Result<u64, EcashError> {
        Ok(self.inner.receive_token(&token).await?)
    }

    pub async fn melt_quote(&self, bolt11_invoice: String) -> Result<EcashMeltQuote, EcashError> {
        Ok(self.inner.melt_quote(&bolt11_invoice).await?.into())
    }

    pub async fn melt(&self, quote_id: String) -> Result<EcashMeltResult, EcashError> {
        Ok(self.inner.melt(&quote_id).await?.into())
    }

    /// NUT-09 restore from the seed; returns unspent sats recovered.
    pub async fn restore(&self) -> Result<u64, EcashError> {
        Ok(self.inner.restore().await?)
    }
}

/// Called once by the generated Dart `RustLib.init()`.
#[frb(init)]
pub fn init_app() {
    // Deliberately no logger: CDK's tracing output (quote ids, mint URLs) is
    // not reviewed for release logs yet. Only install the panic backtrace hook.
    flutter_rust_bridge::setup_default_user_utils();
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn error_codes_map_to_dart_names() {
        let e: EcashError = CashuError::MintNotAllowed {
            mint_url: "https://evil.example".into(),
        }
        .into();
        assert_eq!(e.code, "mintNotAllowed");
        let e: EcashError = CashuError::Network {
            message: "x".into(),
        }
        .into();
        assert_eq!(e.code, "network");
        let e: EcashError = CashuError::Internal {
            message: "x".into(),
        }
        .into();
        assert_eq!(e.code, "internal");
    }

    #[test]
    fn mint_allow_list_is_test_mint_only() {
        assert_eq!(default_mint_url(), "https://testnut.cashudevkit.org");
        assert!(is_mint_allowed("https://testnut.cashudevkit.org/".into()));
        assert!(!is_mint_allowed(
            "https://mint.minibits.cash/Bitcoin".into()
        ));
    }

    #[test]
    fn generated_mnemonic_has_12_words_and_differs() {
        let a = generate_mnemonic().unwrap();
        let b = generate_mnemonic().unwrap();
        assert_eq!(a.split_whitespace().count(), 12);
        assert_ne!(a, b);
    }

    #[test]
    fn decode_token_rejects_garbage() {
        assert_eq!(
            decode_token("nope".into()).err().unwrap().code,
            "invalidToken"
        );
    }

    #[tokio::test]
    async fn open_rejects_unlisted_mint() {
        let m = generate_mnemonic().unwrap();
        let r = EcashWallet::open(":memory:".into(), "https://evil.example".into(), m).await;
        let err = r.err().unwrap();
        assert_eq!(err.code, "mintNotAllowed");
    }

    #[tokio::test]
    async fn open_test_mint_offline_and_zero_amount_is_invalid() {
        let m = generate_mnemonic().unwrap();
        let w = EcashWallet::open(":memory:".into(), default_mint_url(), m)
            .await
            .unwrap();
        assert_eq!(w.mint_url(), "https://testnut.cashudevkit.org");
        assert_eq!(w.balance().await.unwrap(), 0);
        let err = w.send_token(0).await.err().unwrap();
        assert_eq!(err.code, "invalidAmount");
        let err = w.receive_token("garbage".into()).await.err().unwrap();
        assert_eq!(err.code, "invalidToken");
    }
}
