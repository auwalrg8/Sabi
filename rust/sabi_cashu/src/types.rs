//! Plain data types returned by the public API. They mirror the Dart models
//! in `lib/features/cashu/domain/cashu_wallet.dart`; timestamps are Unix
//! seconds (Dart side converts to `DateTime`).

/// State of a mint quote (NUT-04). Mirrors Dart `MintQuoteState`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum MintQuoteState {
    /// Invoice not paid yet.
    Unpaid,
    /// Invoice paid; ecash can be minted.
    Paid,
    /// Ecash already minted for this quote.
    Issued,
}

/// A request to mint ecash: pay `request` (a BOLT11 invoice) to fund it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MintQuote {
    /// Quote id.
    pub id: String,
    /// BOLT11 invoice to pay.
    pub request: String,
    /// Amount in sats.
    pub amount_sats: u64,
    /// Current state.
    pub state: MintQuoteState,
    /// Expiry, Unix seconds (0 if the mint gave none).
    pub expiry_unix: u64,
}

/// A quote for paying a Lightning invoice with ecash (NUT-05).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MeltQuote {
    /// Quote id.
    pub id: String,
    /// The BOLT11 invoice that will be paid.
    pub request: String,
    /// Invoice amount in sats.
    pub amount_sats: u64,
    /// Maximum Lightning fee the mint may charge; unused reserve is returned
    /// as change.
    pub fee_reserve_sats: u64,
    /// Expiry, Unix seconds (0 if the mint gave none).
    pub expiry_unix: u64,
}

/// Outcome of a melt (paying a Lightning invoice with ecash).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MeltResult {
    /// True when the mint reports the invoice as paid.
    pub paid: bool,
    /// Invoice amount in sats.
    pub amount_sats: u64,
    /// Fee actually paid in sats (after change is returned).
    pub fee_paid_sats: u64,
    /// Lightning payment preimage (hex), if the mint returned one.
    pub preimage: Option<String>,
}

/// What an encoded token claims, read offline without contacting the mint
/// (see [`crate::decode_token`]). The amount is *claimed*: only the mint can
/// tell whether the proofs are valid and unspent.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TokenSummary {
    /// Sum of the token's proofs, in sats.
    pub amount_sats: u64,
    /// The mint that issued the token, as written in the token.
    pub mint_url: String,
    /// Whether that mint is in [`crate::ALLOWED_MINT_URLS`]. Tokens from
    /// other mints must not be auto-claimed (spec D6).
    pub mint_allowed: bool,
}

/// Balances of one mint's wallet, in sats. Reads local storage only.
///
/// `pending` and `reserved` ecash is not spendable right now: it belongs to
/// an operation that has not finished (a melt the mint is still paying, a
/// send or receive interrupted by a crash). [`crate::SabiCashu::recover`]
/// settles it: back into `spendable`, or spent.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Balances {
    /// Unspent ecash that can be used now (same as `balance()`).
    pub spendable_sats: u64,
    /// Ecash in flight at the mint (e.g. a melt still being paid).
    pub pending_sats: u64,
    /// Ecash set aside by an operation that has not finished.
    pub reserved_sats: u64,
}

impl Balances {
    /// Ecash that is not spendable yet but still belongs to this wallet
    /// unless the operation completes: `pending + reserved`.
    pub fn unsettled_sats(&self) -> u64 {
        self.pending_sats.saturating_add(self.reserved_sats)
    }
}

/// What [`crate::SabiCashu::recover`] did with interrupted operations.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct RecoveryReport {
    /// Operations completed after the interruption.
    pub recovered: u32,
    /// Operations rolled back; their ecash is spendable again.
    pub compensated: u32,
    /// Operations still waiting (mint unreachable, payment pending). Call
    /// `recover` again later.
    pub skipped: u32,
    /// Operations that could not be recovered.
    pub failed: u32,
}

/// State of a melt quote (NUT-05) as this wallet knows it.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum MeltState {
    /// Not paid; any ecash reserved for it has been released.
    Unpaid,
    /// The mint is still paying the invoice.
    Pending,
    /// The invoice was paid.
    Paid,
    /// The payment failed; the ecash was returned.
    Failed,
    /// The mint reported an unknown state.
    Unknown,
}

/// Status of a melt quote, from [`crate::SabiCashu::melt_status`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MeltStatus {
    /// Current state.
    pub state: MeltState,
    /// Invoice amount in sats.
    pub amount_sats: u64,
    /// Lightning payment preimage (hex), once paid.
    pub preimage: Option<String>,
}
