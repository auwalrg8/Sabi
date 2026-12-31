//! Error type for the public API.
//!
//! [`CashuErrorCode`] mirrors the Dart `CashuErrorCode` enum in
//! `lib/features/cashu/domain/cashu_wallet.dart` one-to-one. Transport
//! failures and everything that is not a user-facing wallet condition map to
//! [`CashuError::Network`] or [`CashuError::Internal`].
//!
//! Messages never contain tokens, proofs, secrets or the seed: they are built
//! from CDK error `Display` output (which describes the failure, not the
//! inputs) and fixed strings in this crate.

use std::fmt;

use cdk::Error as CdkError;

/// User-facing wallet error codes, one-to-one with Dart `CashuErrorCode`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum CashuErrorCode {
    /// Amount is zero, outside the mint's limits, or otherwise unusable.
    InvalidAmount,
    /// Not enough spendable ecash for the operation (including fees).
    InsufficientBalance,
    /// The quote id is unknown to this wallet or the mint.
    QuoteNotFound,
    /// The mint quote's Lightning invoice has not been paid yet.
    QuoteNotPaid,
    /// Ecash for this mint quote was already issued.
    QuoteAlreadyIssued,
    /// The token string is malformed, for another mint/unit, or not verifiable.
    InvalidToken,
    /// The token's proofs were already spent (or are pending in another spend).
    TokenAlreadySpent,
    /// The Lightning invoice is malformed, amountless, or not payable.
    InvalidInvoice,
}

impl CashuErrorCode {
    /// The Dart enum value name (`CashuErrorCode.<name>`), handy for the
    /// bridge layer.
    pub fn dart_name(self) -> &'static str {
        match self {
            Self::InvalidAmount => "invalidAmount",
            Self::InsufficientBalance => "insufficientBalance",
            Self::QuoteNotFound => "quoteNotFound",
            Self::QuoteNotPaid => "quoteNotPaid",
            Self::QuoteAlreadyIssued => "quoteAlreadyIssued",
            Self::InvalidToken => "invalidToken",
            Self::TokenAlreadySpent => "tokenAlreadySpent",
            Self::InvalidInvoice => "invalidInvoice",
        }
    }
}

/// Error returned by every fallible [`crate::SabiCashu`] method.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum CashuError {
    /// A wallet-level condition the UI should explain to the user.
    Wallet {
        /// Machine-readable code (matches Dart `CashuErrorCode`).
        code: CashuErrorCode,
        /// Human-readable detail. Never contains secrets or tokens.
        message: String,
    },
    /// The mint could not be reached or returned a transport-level failure.
    Network {
        /// Human-readable detail.
        message: String,
    },
    /// The mint URL is not in [`crate::ALLOWED_MINT_URLS`], so the wallet
    /// refused to open (`docs/SAKO_SPEC.md` D6: unknown mints must not be
    /// used automatically).
    ///
    /// Dart's `CashuErrorCode` has no matching value yet: the bridge layer
    /// must map this variant explicitly (for example to an "unknown mint"
    /// state), not fold it into a generic failure.
    MintNotAllowed {
        /// The rejected mint URL, as given (trimmed). Not a secret.
        mint_url: String,
    },
    /// Anything else: storage failures, invalid configuration, unexpected
    /// mint responses, bugs.
    Internal {
        /// Human-readable detail.
        message: String,
    },
}

impl CashuError {
    pub(crate) fn wallet(code: CashuErrorCode, message: impl Into<String>) -> Self {
        Self::Wallet {
            code,
            message: message.into(),
        }
    }

    pub(crate) fn internal(message: impl Into<String>) -> Self {
        Self::Internal {
            message: message.into(),
        }
    }

    /// The wallet error code, if this is a [`CashuError::Wallet`].
    pub fn code(&self) -> Option<CashuErrorCode> {
        match self {
            Self::Wallet { code, .. } => Some(*code),
            _ => None,
        }
    }
}

impl fmt::Display for CashuError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Wallet { code, message } => write!(f, "{}: {}", code.dart_name(), message),
            Self::Network { message } => write!(f, "network: {message}"),
            Self::MintNotAllowed { mint_url } => {
                write!(f, "mint not allowed: {mint_url} is not in the allow-list")
            }
            Self::Internal { message } => write!(f, "internal: {message}"),
        }
    }
}

impl std::error::Error for CashuError {}

/// Which public operation produced a CDK error. A few CDK errors mean
/// different things depending on context (for example `UnsupportedUnit` while
/// receiving means "this token is not a sat token").
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Op {
    Open,
    Balance,
    MintQuote,
    CheckMintQuote,
    Mint,
    Send,
    Receive,
    MeltQuote,
    Melt,
    Restore,
    Recover,
    LightningAddress,
}

/// Map a CDK error to the public error type.
pub(crate) fn map_cdk_error(err: CdkError, op: Op) -> CashuError {
    use CashuErrorCode as C;

    let message = err.to_string();
    let code = match &err {
        // Amounts
        CdkError::AmountOutofLimitRange(..)
        | CdkError::AmountUndefined
        | CdkError::SplitValuesGreater
        | CdkError::AmountOverflow
        | CdkError::IncorrectQuoteAmount
        | CdkError::AmountError(_) => Some(C::InvalidAmount),

        // Balance
        CdkError::InsufficientFunds => Some(C::InsufficientBalance),

        // Quotes
        CdkError::UnknownQuote => Some(C::QuoteNotFound),
        CdkError::UnpaidQuote | CdkError::PendingQuote => Some(C::QuoteNotPaid),
        CdkError::IssuedQuote => Some(C::QuoteAlreadyIssued),

        // Tokens
        CdkError::TokenAlreadySpent | CdkError::TokenPending => Some(C::TokenAlreadySpent),
        CdkError::NUT00(_)
        | CdkError::DHKE(_)
        | CdkError::NUT10(_)
        | CdkError::NUT11(_)
        | CdkError::NUT12(_)
        | CdkError::NUT14(_)
        | CdkError::IncorrectMint
        | CdkError::MultiMintTokenNotSupported
        | CdkError::CouldNotVerifyDleq
        | CdkError::DleqProofNotProvided
        | CdkError::P2PKConditionsNotMet(_)
        | CdkError::LocktimeNotProvided
        | CdkError::PreimageNotProvided
        | CdkError::DuplicateInputs
        | CdkError::Secret(_) => Some(C::InvalidToken),
        CdkError::UnsupportedUnit | CdkError::UnknownKeySet | CdkError::KeysetUnknown(_)
            if op == Op::Receive =>
        {
            Some(C::InvalidToken)
        }

        // Invoices
        CdkError::Invoice(_)
        | CdkError::InvalidInvoice
        | CdkError::InvalidPaymentRequest
        | CdkError::InvoiceAmountUndefined
        | CdkError::AmountLessNotAllowed
        | CdkError::AmountlessInvoiceNotSupported(..)
        | CdkError::RequestAlreadyPaid
        | CdkError::Bolt12parse => Some(C::InvalidInvoice),
        CdkError::PaymentFailed if op == Op::MeltQuote => Some(C::InvalidInvoice),

        _ => None,
    };

    if let Some(code) = code {
        return CashuError::Wallet { code, message };
    }

    match &err {
        CdkError::HttpError(None, _)
        | CdkError::HttpError(Some(500..=599), _)
        | CdkError::Timeout
        | CdkError::CouldNotGetMintInfo => CashuError::Network { message },
        // CDK reports every NpubCash server failure (unreachable, refused,
        // locking not confirmed) as a custom error. The app retries later.
        CdkError::Custom(_) if op == Op::LightningAddress => CashuError::Network { message },
        _ => CashuError::Internal { message },
    }
}

#[cfg(test)]
mod tests {
    use cdk::error::{ErrorCode, ErrorResponse};

    use super::*;

    use CashuErrorCode as C;
    use CdkError as E;

    /// Assert that `err`, raised during `op`, maps to wallet code `expected`.
    fn check(err: CdkError, op: Op, expected: CashuErrorCode) {
        let label = err.to_string();
        assert_eq!(
            map_cdk_error(err, op).code(),
            Some(expected),
            "{label} in {op:?}"
        );
    }

    /// "wallet", "network" or "internal".
    fn kind(err: CashuError) -> &'static str {
        match err {
            CashuError::Wallet { .. } => "wallet",
            CashuError::Network { .. } => "network",
            CashuError::MintNotAllowed { .. } => "mint_not_allowed",
            CashuError::Internal { .. } => "internal",
        }
    }

    /// A CDK error as the wallet sees it when the mint answers with `code`.
    fn from_mint(code: ErrorCode) -> CdkError {
        ErrorResponse::new(code, String::new()).into()
    }

    #[test]
    fn maps_wallet_codes() {
        check(E::InsufficientFunds, Op::Send, C::InsufficientBalance);
        check(E::InsufficientFunds, Op::Melt, C::InsufficientBalance);
        check(E::UnknownQuote, Op::Mint, C::QuoteNotFound);
        check(E::UnknownQuote, Op::Melt, C::QuoteNotFound);
        check(E::UnpaidQuote, Op::Mint, C::QuoteNotPaid);
        check(E::PendingQuote, Op::Mint, C::QuoteNotPaid);
        check(E::IssuedQuote, Op::Mint, C::QuoteAlreadyIssued);
        check(E::TokenAlreadySpent, Op::Receive, C::TokenAlreadySpent);
        check(E::TokenPending, Op::Receive, C::TokenAlreadySpent);
        check(E::IncorrectMint, Op::Receive, C::InvalidToken);
        check(E::UnsupportedUnit, Op::Receive, C::InvalidToken);
        check(E::InvalidInvoice, Op::MeltQuote, C::InvalidInvoice);
        check(E::InvoiceAmountUndefined, Op::MeltQuote, C::InvalidInvoice);
        check(E::RequestAlreadyPaid, Op::MeltQuote, C::InvalidInvoice);
        check(E::AmountUndefined, Op::MintQuote, C::InvalidAmount);
        let out_of_range = E::AmountOutofLimitRange(0.into(), 0.into(), 0.into());
        check(out_of_range, Op::MintQuote, C::InvalidAmount);
    }

    #[test]
    fn mint_error_responses_map_through_cdk() {
        // The mint's NUT error codes arrive as ErrorResponse and CDK converts
        // them to `cdk::Error`; check the ones the app cares about.
        let spent = from_mint(ErrorCode::TokenAlreadySpent);
        check(spent, Op::Receive, C::TokenAlreadySpent);
        let unpaid = from_mint(ErrorCode::QuoteNotPaid);
        check(unpaid, Op::Mint, C::QuoteNotPaid);
        let issued = from_mint(ErrorCode::TokensAlreadyIssued);
        check(issued, Op::Mint, C::QuoteAlreadyIssued);
    }

    #[test]
    fn unsupported_unit_outside_receive_is_internal() {
        let err = map_cdk_error(E::UnsupportedUnit, Op::MintQuote);
        assert_eq!(kind(err), "internal");
    }

    #[test]
    fn transport_failures_are_network() {
        let refused = E::HttpError(None, "connection refused".into());
        let unavailable = E::HttpError(Some(503), "unavailable".into());
        for err in [refused, unavailable, E::Timeout] {
            assert_eq!(kind(map_cdk_error(err, Op::Balance)), "network");
        }
    }

    #[test]
    fn everything_else_is_internal() {
        let custom = E::Custom("boom".into());
        assert_eq!(kind(map_cdk_error(custom, Op::Restore)), "internal");
        let bad_request = E::HttpError(Some(400), "bad".into());
        assert_eq!(kind(map_cdk_error(bad_request, Op::Open)), "internal");
    }

    #[test]
    fn dart_names_match_dart_enum() {
        let all = [
            (CashuErrorCode::InvalidAmount, "invalidAmount"),
            (CashuErrorCode::InsufficientBalance, "insufficientBalance"),
            (CashuErrorCode::QuoteNotFound, "quoteNotFound"),
            (CashuErrorCode::QuoteNotPaid, "quoteNotPaid"),
            (CashuErrorCode::QuoteAlreadyIssued, "quoteAlreadyIssued"),
            (CashuErrorCode::InvalidToken, "invalidToken"),
            (CashuErrorCode::TokenAlreadySpent, "tokenAlreadySpent"),
            (CashuErrorCode::InvalidInvoice, "invalidInvoice"),
        ];
        for (code, name) in all {
            assert_eq!(code.dart_name(), name);
        }
    }
}
