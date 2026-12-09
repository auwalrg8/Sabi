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
