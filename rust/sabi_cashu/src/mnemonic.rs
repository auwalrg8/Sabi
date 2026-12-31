//! The separate BIP-39 mnemonic used for the ecash beta.
//!
//! `docs/SAKO_SPEC.md` (section 12 point 12 "Keys", acceptance A4): in week 1
//! the ecash seed comes from a **separate generated mnemonic** kept in secure
//! storage, never from the main Breez wallet mnemonic. This module only
//! generates and validates such a phrase and turns it into the 64-byte BIP-39
//! seed. Wallets created since the one-recovery-phrase change derive the
//! ecash phrase from the main phrase instead (`crate::derive`, BIP-85);
//! random phrases remain for wallets made before it.
//!
//! Seed derivation matches CDK: every place in `cdk`/`cashu` 0.18.7 that
//! turns a mnemonic into a wallet or mint seed calls
//! `bip39::Mnemonic::to_seed_normalized("")` (or `to_seed("")`), i.e. the
//! standard BIP-39 PBKDF2 with an **empty passphrase**.

use std::fmt;

use bip39::{Language, Mnemonic};
use zeroize::Zeroizing;

use crate::{CashuError, SEED_LEN};

/// Word count of a generated beta mnemonic (128 bits of entropy).
pub const BETA_MNEMONIC_WORDS: usize = 12;

/// Entropy bytes for a [`BETA_MNEMONIC_WORDS`]-word mnemonic.
const BETA_ENTROPY_LEN: usize = BETA_MNEMONIC_WORDS / 3 * 4;

/// A freshly generated beta mnemonic phrase.
///
/// The phrase is wiped from memory when this value is dropped. `Debug` prints
/// `[REDACTED]`, and there is no `Display` impl, so it cannot end up in a log
/// line by accident. Read it with [`BetaMnemonic::expose_phrase`] only to
/// hand it to secure storage (or to show it to the user for backup).
pub struct BetaMnemonic {
    phrase: Zeroizing<String>,
}

impl BetaMnemonic {
    pub(crate) fn from_phrase(phrase: String) -> Self {
        Self {
            phrase: Zeroizing::new(phrase),
        }
    }

    /// The space-separated English BIP-39 phrase. Treat it as a secret: never
    /// log it, put it in analytics or crash reports, or store it outside
    /// secure storage.
    pub fn expose_phrase(&self) -> &str {
        self.phrase.as_str()
    }
}

impl fmt::Debug for BetaMnemonic {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("BetaMnemonic([REDACTED])")
    }
}

/// Generate a new 12-word English BIP-39 mnemonic for the ecash beta from OS
/// randomness (`getrandom`).
///
/// Store the result in secure storage and pass it to
/// [`crate::SabiCashu::from_mnemonic`]. It must be a different phrase from the
/// main Breez wallet mnemonic.
pub fn generate_beta_mnemonic() -> Result<BetaMnemonic, CashuError> {
    let mut entropy = Zeroizing::new([0u8; BETA_ENTROPY_LEN]);
    getrandom::getrandom(entropy.as_mut_slice())
        .map_err(|e| CashuError::internal(format!("OS randomness unavailable: {e}")))?;
    let mnemonic = Mnemonic::from_entropy_in(Language::English, entropy.as_slice())
        .map_err(|_| CashuError::internal("could not build mnemonic from entropy"))?;
    Ok(BetaMnemonic {
        phrase: Zeroizing::new(mnemonic.to_string()),
    })
}

/// Validate an English BIP-39 phrase (12 or 24 words, checksum) and derive
/// its 64-byte seed with the empty passphrase, as CDK does.
///
/// Error messages never contain the phrase or any of its words.
pub(crate) fn seed_from_mnemonic(phrase: &str) -> Result<Zeroizing<[u8; SEED_LEN]>, CashuError> {
    let words = phrase.split_whitespace().count();
    if words != 12 && words != 24 {
        return Err(CashuError::internal(format!(
            "mnemonic must have 12 or 24 words, got {words}"
        )));
    }
    let mnemonic = Mnemonic::parse_in(Language::English, phrase).map_err(|e| {
        let reason = match e {
            bip39::Error::InvalidChecksum => "checksum does not match",
            bip39::Error::UnknownWord(_) => "contains a word not in the English BIP-39 list",
            _ => "not a valid BIP-39 phrase",
        };
        CashuError::internal(format!("invalid mnemonic: {reason}"))
    })?;
    Ok(Zeroizing::new(mnemonic.to_seed_normalized("")))
}

#[cfg(test)]
mod tests {
    use super::*;

    const ABANDON_12: &str = "abandon abandon abandon abandon abandon abandon \
                              abandon abandon abandon abandon abandon about";

    fn is_internal(r: Result<Zeroizing<[u8; SEED_LEN]>, CashuError>) -> bool {
        matches!(r, Err(CashuError::Internal { .. }))
    }

    #[test]
    fn derives_standard_bip39_seed_with_empty_passphrase() {
        // Well-known BIP-39 vector: "abandon x11 about", passphrase "".
        let expected = "5eb00bbddcf069084889a8ab9155568165f5c453ccb85e70811aaed6f6da5fc1\
                        9a5ac40b389cd370d086206dec8aa6c43daea6690f20ad3d8d48b2d2ce9e38e4";
        let seed = match seed_from_mnemonic(ABANDON_12) {
            Ok(s) => s,
            Err(e) => unreachable!("valid mnemonic rejected: {e}"),
        };
        let hex: String = seed.iter().map(|b| format!("{b:02x}")).collect();
        assert_eq!(hex, expected);

        // Same as calling bip39 the way CDK does.
        let cdk_way = Mnemonic::parse_in(Language::English, ABANDON_12)
            .map(|m| m.to_seed_normalized(""))
            .ok();
        assert_eq!(Some(*seed), cdk_way);
    }

    #[test]
    fn accepts_24_words_and_extra_whitespace() {
        let mut words = vec!["abandon"; 23];
        words.push("art");
        assert!(seed_from_mnemonic(&words.join(" ")).is_ok());
        let spaced = format!("  {}\n", ABANDON_12.replace(' ', "   "));
        assert_eq!(
            seed_from_mnemonic(&spaced).ok().map(|s| *s),
            seed_from_mnemonic(ABANDON_12).ok().map(|s| *s)
        );
    }

    #[test]
    fn rejects_bad_checksum() {
        let bad = ABANDON_12.replace("about", "abandon");
        let err = seed_from_mnemonic(&bad).err();
        let msg = err.as_ref().map(ToString::to_string).unwrap_or_default();
        assert!(msg.contains("checksum"), "{msg}");
        assert!(!msg.contains("abandon"), "error leaks words: {msg}");
    }

    #[test]
    fn rejects_wrong_word_count() {
        // 15/18/21 are valid BIP-39 but not accepted here.
        for n in [0usize, 1, 11, 13, 15, 18, 21, 23, 25] {
            let phrase = vec!["abandon"; n].join(" ");
            assert!(is_internal(seed_from_mnemonic(&phrase)), "{n} words");
        }
    }

    #[test]
    fn rejects_unknown_words() {
        let bad = ABANDON_12.replace("about", "bitcoinz");
        assert!(is_internal(seed_from_mnemonic(&bad)));
        let upper = ABANDON_12.to_uppercase();
        assert!(is_internal(seed_from_mnemonic(&upper)));
    }

    #[test]
    fn generated_mnemonics_are_valid_12_words_and_unique() {
        let mut seen = std::collections::HashSet::new();
        for _ in 0..32 {
            let m = match generate_beta_mnemonic() {
                Ok(m) => m,
                Err(e) => unreachable!("generation failed: {e}"),
            };
            let phrase = m.expose_phrase();
            assert_eq!(phrase.split(' ').count(), BETA_MNEMONIC_WORDS);
            assert!(seed_from_mnemonic(phrase).is_ok());
            assert!(seen.insert(phrase.to_owned()), "duplicate mnemonic");
        }
    }

    #[test]
    fn debug_is_redacted() {
        let m = match generate_beta_mnemonic() {
            Ok(m) => m,
            Err(e) => unreachable!("generation failed: {e}"),
        };
        let dbg = format!("{m:?}");
        // A fixed string, so no word of the phrase can appear in it.
        assert_eq!(dbg, "BetaMnemonic([REDACTED])");
        assert!(!m.expose_phrase().is_empty());
    }
}
