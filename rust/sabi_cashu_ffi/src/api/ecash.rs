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

/// Spendable, pending and reserved ecash at one mint, in sats. Pending and
/// reserved ecash belongs to an unfinished operation; `recover` settles it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct EcashBalances {
    pub spendable_sats: u64,
    pub pending_sats: u64,
    pub reserved_sats: u64,
}

/// What `EcashWallet.recover` did with interrupted operations.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct EcashRecoveryReport {
    /// Completed after the interruption.
    pub recovered: u32,
    /// Rolled back; the ecash is spendable again.
    pub compensated: u32,
    /// Still waiting (mint unreachable, payment pending); retry later.
    pub skipped: u32,
    /// Could not be recovered.
    pub failed: u32,
}

/// Mirrors `sabi_cashu::MeltState`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EcashMeltState {
    Unpaid,
    Pending,
    Paid,
    Failed,
    Unknown,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EcashMeltStatus {
    pub state: EcashMeltState,
    pub amount_sats: u64,
    pub preimage: Option<String>,
}

impl From<sabi_cashu::Balances> for EcashBalances {
    fn from(b: sabi_cashu::Balances) -> Self {
        EcashBalances {
            spendable_sats: b.spendable_sats,
            pending_sats: b.pending_sats,
            reserved_sats: b.reserved_sats,
        }
    }
}

impl From<sabi_cashu::RecoveryReport> for EcashRecoveryReport {
    fn from(r: sabi_cashu::RecoveryReport) -> Self {
        EcashRecoveryReport {
            recovered: r.recovered,
            compensated: r.compensated,
            skipped: r.skipped,
            failed: r.failed,
        }
    }
}

impl From<sabi_cashu::MeltStatus> for EcashMeltStatus {
    fn from(s: sabi_cashu::MeltStatus) -> Self {
        EcashMeltStatus {
            state: match s.state {
                sabi_cashu::MeltState::Unpaid => EcashMeltState::Unpaid,
                sabi_cashu::MeltState::Pending => EcashMeltState::Pending,
                sabi_cashu::MeltState::Paid => EcashMeltState::Paid,
                sabi_cashu::MeltState::Failed => EcashMeltState::Failed,
                sabi_cashu::MeltState::Unknown => EcashMeltState::Unknown,
            },
            amount_sats: s.amount_sats,
            preimage: s.preimage,
        }
    }
}

/// The beta's default (test) mint, `https://testnut.cashudevkit.org`.
#[frb(sync)]
pub fn default_mint_url() -> String {
    sabi_cashu::DEFAULT_MINT_URL.to_string()
}

/// Same check the wallet constructors apply, against the caller's list of
/// user-approved mints.
#[frb(sync)]
pub fn is_mint_allowed(mint_url: String, allowed_mints: Vec<String>) -> bool {
    sabi_cashu::is_mint_allowed(&mint_url, &allowed_mints)
}

/// A fresh 12-word English BIP-39 phrase from OS randomness, for the
/// separate ecash seed. The caller must put it straight into secure storage.
#[frb(sync)]
pub fn generate_mnemonic() -> Result<String, EcashError> {
    let m = sabi_cashu::generate_beta_mnemonic()?;
    Ok(m.expose_phrase().to_string())
}

/// The ecash phrase for the main wallet phrase (BIP-85, 12 words, index 0):
/// one-way, the same on every device. Put it straight into secure storage.
#[frb(sync)]
pub fn derive_ecash_mnemonic(main_mnemonic: String) -> Result<String, EcashError> {
    let m = sabi_cashu::derive_ecash_mnemonic(&main_mnemonic)?;
    Ok(m.expose_phrase().to_string())
}

/// The Nostr secret key (64 hex) of an ecash phrase (NIP-06): the key behind
/// the wallet's Lightning address. Put it straight into secure storage.
#[frb(sync)]
pub fn derive_nostr_secret_hex(ecash_mnemonic: String) -> Result<String, EcashError> {
    let hex = sabi_cashu::derive_nostr_secret_hex(&ecash_mnemonic)?;
    Ok(hex.as_str().to_string())
}

/// What a token claims, read offline (no mint contact, proofs unverified).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EcashTokenSummary {
    pub amount_sats: u64,
    pub mint_url: String,
    /// False for mints outside the allow-list: do not auto-claim (spec D6).
    pub mint_allowed: bool,
}

/// Decode a `cashuA`/`cashuB` token offline. `mint_allowed` is checked
/// against `allowed_mints`. Throws `invalidToken` for garbage or non-sat
/// tokens.
#[frb(sync)]
pub fn decode_token(
    token: String,
    allowed_mints: Vec<String>,
) -> Result<EcashTokenSummary, EcashError> {
    let s = sabi_cashu::decode_token(&token, &allowed_mints)?;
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
    /// mint not in `allowed_mints` with code `mintNotAllowed`.
    pub async fn open(
        db_path: String,
        mint_url: String,
        mnemonic: String,
        allowed_mints: Vec<String>,
    ) -> Result<EcashWallet, EcashError> {
        let mnemonic = Zeroizing::new(mnemonic);
        let inner =
            SabiCashu::from_mnemonic(&db_path, &mint_url, mnemonic.as_str(), &allowed_mints)
                .await?;
        Ok(EcashWallet { inner })
    }

    /// A wallet for another mint sharing this wallet's key and database
    /// (balances stay per mint). Refuses any mint not in `allowed_mints`.
    #[frb(sync)]
    pub fn for_mint(
        &self,
        mint_url: String,
        allowed_mints: Vec<String>,
    ) -> Result<EcashWallet, EcashError> {
        let inner = self.inner.for_mint(&mint_url, &allowed_mints)?;
        Ok(EcashWallet { inner })
    }

    #[frb(sync, getter)]
    pub fn mint_url(&self) -> String {
        self.inner.mint_url()
    }

    pub async fn balance(&self) -> Result<u64, EcashError> {
        Ok(self.inner.balance().await?)
    }

    /// Spendable, pending and reserved ecash at this mint (local only).
    pub async fn balances(&self) -> Result<EcashBalances, EcashError> {
        Ok(self.inner.balances().await?.into())
    }

    /// Finish or roll back operations interrupted by a crash or a lost
    /// connection (CDK `recover_incomplete_sagas`). Needs the mint; run it in
    /// the background, not alongside another operation on this mint.
    pub async fn recover(&self) -> Result<EcashRecoveryReport, EcashError> {
        Ok(self.inner.recover().await?.into())
    }

    /// State of a melt quote this wallet created; settles an interrupted
    /// melt for it first if it can.
    pub async fn melt_status(&self, quote_id: String) -> Result<EcashMeltStatus, EcashError> {
        Ok(self.inner.melt_status(&quote_id).await?.into())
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

    /// Sako beta (SABI_SAKO_BETA): like `send_token`, but the token
    /// is P2PK-locked (NUT-11) to the receiver's compressed public key
    /// (66 hex chars) taken from their NUT-18 payment request. Only the
    /// holder of the matching secret key can redeem it. There is no Dart
    /// call to redeem a locked token yet: where the receiver's key lives is
    /// still undecided (docs/SAKO_SEALING.md section 6).
    pub async fn send_token_locked(
        &self,
        amount_sats: u64,
        receiver_pubkey_hex: String,
    ) -> Result<String, EcashError> {
        Ok(self
            .inner
            .send_token_locked(amount_sats, &receiver_pubkey_hex)
            .await?)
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

    /// Move all spendable ecash at this mint into `target` (same mint, other
    /// seed) in one swap. Returns the sats `target` received (0 if none).
    pub async fn move_all_to(&self, target: &EcashWallet) -> Result<u64, EcashError> {
        Ok(self.inner.move_all_to(&target.inner).await?)
    }

    /// The wallet's Lightning address, `<npub>@npubx.cash`. Derived from the
    /// ecash seed; the same on every mint. Does not contact anything.
    #[frb(sync)]
    pub fn lightning_address(&self) -> Result<String, EcashError> {
        Ok(self.inner.lightning_address()?)
    }

    /// Mint the ecash paid to the Lightning address into this wallet's mint
    /// and return the sats added (0 if none). The first call also points
    /// npubx.cash at this mint and turns on NUT-20 quote locking.
    pub async fn claim_lightning_address(&self) -> Result<u64, EcashError> {
        Ok(self.inner.claim_lightning_address().await?)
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

    fn testnut() -> Vec<String> {
        vec![default_mint_url()]
    }

    #[test]
    fn mint_allow_list_comes_from_the_caller() {
        assert_eq!(default_mint_url(), "https://testnut.cashudevkit.org");
        assert!(is_mint_allowed(
            "https://testnut.cashudevkit.org/".into(),
            testnut()
        ));
        assert!(!is_mint_allowed(default_mint_url(), vec![]));
        let user = "https://mint.example.com".to_string();
        assert!(!is_mint_allowed(user.clone(), testnut()));
        assert!(is_mint_allowed(
            user.clone(),
            vec![default_mint_url(), user.clone()]
        ));
        assert!(!is_mint_allowed(
            "http://mint.example.com".into(),
            vec!["http://mint.example.com".into()]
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
            decode_token("nope".into(), testnut()).err().unwrap().code,
            "invalidToken"
        );
    }

    #[tokio::test]
    async fn open_rejects_unlisted_mint() {
        let m = generate_mnemonic().unwrap();
        let r = EcashWallet::open(
            ":memory:".into(),
            "https://evil.example".into(),
            m.clone(),
            testnut(),
        )
        .await;
        let err = r.err().unwrap();
        assert_eq!(err.code, "mintNotAllowed");
        let r = EcashWallet::open(":memory:".into(), default_mint_url(), m, vec![]).await;
        assert_eq!(r.err().unwrap().code, "mintNotAllowed");
    }

    #[tokio::test]
    async fn for_mint_opens_user_mints_only() {
        let m = generate_mnemonic().unwrap();
        let user = "https://mint.example.com".to_string();
        let list = vec![default_mint_url(), user.clone()];
        let w = EcashWallet::open(":memory:".into(), default_mint_url(), m, list.clone())
            .await
            .unwrap();
        let other = w.for_mint(user.clone(), list).unwrap();
        assert_eq!(other.mint_url(), "https://mint.example.com");
        assert_eq!(other.balance().await.unwrap(), 0);
        let err = w.for_mint(user, testnut()).err().unwrap();
        assert_eq!(err.code, "mintNotAllowed");
    }

    #[tokio::test]
    async fn open_test_mint_offline_and_zero_amount_is_invalid() {
        let m = generate_mnemonic().unwrap();
        let w = EcashWallet::open(":memory:".into(), default_mint_url(), m, testnut())
            .await
            .unwrap();
        assert_eq!(w.mint_url(), "https://testnut.cashudevkit.org");
        assert_eq!(w.balance().await.unwrap(), 0);
        let b = w.balances().await.unwrap();
        assert_eq!(
            (b.spendable_sats, b.pending_sats, b.reserved_sats),
            (0, 0, 0)
        );
        // Nothing interrupted: recovery has nothing to do and needs no mint.
        let r = w.recover().await.unwrap();
        assert_eq!(
            (r.recovered, r.compensated, r.skipped, r.failed),
            (0, 0, 0, 0)
        );
        let err = w.melt_status("nope".into()).await.err().unwrap();
        assert_eq!(err.code, "quoteNotFound");
        let err = w.send_token(0).await.err().unwrap();
        assert_eq!(err.code, "invalidAmount");
        let err = w.receive_token("garbage".into()).await.err().unwrap();
        assert_eq!(err.code, "invalidToken");
    }
}
