//! One recovery phrase: the ecash seed and the Nostr identity derived from
//! the main wallet phrase.
//!
//! Design and security review: `docs/ONE_RECOVERY_PHRASE.md`. It replaces
//! the week-1 rule of `docs/SAKO_SPEC.md` (section 12 point 12, A4) that the
//! ecash seed is a separate random phrase.
//!
//! ```text
//! main phrase --BIP-85--> ecash phrase (12 words) --NIP-06--> Nostr key
//! ```
//!
//! * The ecash phrase is the BIP-85 "BIP39" application (path
//!   `m/83696968'/39'/0'/12'/{index}'`, English, 12 words). BIP-85 is one-way:
//!   the ecash phrase, or anything derived from it, reveals nothing about the
//!   main phrase.
//! * The Nostr key is NIP-06 (`m/44'/1237'/0'/0/0`) of the ecash seed: the
//!   same key CDK uses for NpubCash, so the Nostr npub and the Lightning
//!   address npub are one and the same.
//!
//! Nothing here logs. Secrets are returned in zeroizing wrappers.

use bip39::{Language, Mnemonic};
use bitcoin::bip32::{ChildNumber, DerivationPath, Xpriv};
use bitcoin::hashes::{Hash, HashEngine, hmac, sha512};
use bitcoin::{Network, secp256k1};
use zeroize::Zeroizing;

use crate::mnemonic::{BetaMnemonic, seed_from_mnemonic};
use crate::{CashuError, SEED_LEN};

/// BIP-85 index of the ecash phrase. Fixed: changing it gives a different
/// ecash wallet and Lightning address.
pub const ECASH_BIP85_INDEX: u32 = 0;

const BIP85_PURPOSE: u32 = 83_696_968;
const BIP85_APP_BIP39: u32 = 39;
const BIP85_LANG_ENGLISH: u32 = 0;
const ECASH_WORDS: u32 = 12;
const ECASH_ENTROPY_LEN: usize = 16;

/// The ecash phrase for the main wallet phrase `main_mnemonic` (12 or 24
/// English words): BIP-85 BIP39, English, 12 words, index
/// [`ECASH_BIP85_INDEX`].
///
/// Same input, same output, on every device. Error messages never contain
/// the phrase.
pub fn derive_ecash_mnemonic(main_mnemonic: &str) -> Result<BetaMnemonic, CashuError> {
    let seed = seed_from_mnemonic(main_mnemonic)?;
    let master = Xpriv::new_master(Network::Bitcoin, seed.as_slice())
        .map_err(|_| CashuError::internal("could not derive master key"))?;
    bip85_bip39_12(&master, ECASH_BIP85_INDEX)
}

/// BIP-85 BIP39 application, English, 12 words, at `index`.
fn bip85_bip39_12(master: &Xpriv, index: u32) -> Result<BetaMnemonic, CashuError> {
    let hardened = |i: u32| {
        ChildNumber::from_hardened_idx(i).map_err(|_| CashuError::internal("bad BIP-85 path index"))
    };
    let path = DerivationPath::from(vec![
        hardened(BIP85_PURPOSE)?,
        hardened(BIP85_APP_BIP39)?,
        hardened(BIP85_LANG_ENGLISH)?,
        hardened(ECASH_WORDS)?,
        hardened(index)?,
    ]);
    let secp = secp256k1::Secp256k1::signing_only();
    let child = master
        .derive_priv(&secp, &path)
        .map_err(|_| CashuError::internal("could not derive BIP-85 key"))?;
    let k = Zeroizing::new(child.private_key.secret_bytes());

    let mut engine = hmac::HmacEngine::<sha512::Hash>::new(b"bip-entropy-from-k");
    engine.input(k.as_slice());
    let entropy = Zeroizing::new(hmac::Hmac::<sha512::Hash>::from_engine(engine).to_byte_array());
    let first = entropy
        .get(..ECASH_ENTROPY_LEN)
        .ok_or_else(|| CashuError::internal("short BIP-85 entropy"))?;

    let mnemonic = Mnemonic::from_entropy_in(Language::English, first)
        .map_err(|_| CashuError::internal("could not build mnemonic from entropy"))?;
    Ok(BetaMnemonic::from_phrase(mnemonic.to_string()))
}

/// The Nostr secret key (32 bytes, lowercase hex) of the ecash phrase
/// `ecash_mnemonic`: NIP-06 `m/44'/1237'/0'/0/0` of its seed. This is the key
/// behind the wallet's Lightning address, so the Nostr npub and the address
/// npub match.
///
/// A secret: never log it; hand it straight to secure storage.
pub fn derive_nostr_secret_hex(ecash_mnemonic: &str) -> Result<Zeroizing<String>, CashuError> {
    let seed: Zeroizing<[u8; SEED_LEN]> = seed_from_mnemonic(ecash_mnemonic)?;
    let key = cdk::wallet::derive_npubcash_secret_key_from_seed(&seed)
        .map_err(|_| CashuError::internal("could not derive Nostr key"))?;
    let bytes = Zeroizing::new(key.to_secret_bytes());
    let mut hex = Zeroizing::new(String::with_capacity(64));
    for b in bytes.iter() {
        hex.push_str(&format!("{b:02x}"));
    }
    Ok(hex)
}

#[cfg(test)]
mod tests {
    use std::str::FromStr;

    use super::*;

    // BIP-85 test vector, application BIP39, English, 12 words, index 0
    // (https://github.com/bitcoin/bips/blob/master/bip-0085.mediawiki).
    const BIP85_MASTER: &str = "xprv9s21ZrQH143K2LBWUUQRFXhucrQqBpKdRRxNVq2zBqsx8HVqFk2uYo8kmbaLLHRdqtQpUm98uKfu3vca1LqdGhUtyoFnCNkfmXRyPXLjbKb";
    const BIP85_12_WORDS: &str =
        "girl mad pet galaxy egg matter matrix prison refuse sense ordinary nose";

    const ABANDON_12: &str = "abandon abandon abandon abandon abandon abandon \
                              abandon abandon abandon abandon abandon about";
    const ZOO_24: &str = "zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo \
                          zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo vote";

    #[test]
    fn matches_the_bip85_test_vector() {
        let master = match Xpriv::from_str(BIP85_MASTER) {
            Ok(m) => m,
            Err(e) => unreachable!("bad test xprv: {e}"),
        };
        let words = match bip85_bip39_12(&master, 0) {
            Ok(w) => w,
            Err(e) => unreachable!("derive failed: {e}"),
        };
        assert_eq!(words.expose_phrase(), BIP85_12_WORDS);
    }

    #[test]
    fn ecash_phrase_is_deterministic_valid_and_not_the_main_phrase() {
        for main in [ABANDON_12, ZOO_24] {
            let a = derive_ecash_mnemonic(main).map(|m| m.expose_phrase().to_owned());
            let b = derive_ecash_mnemonic(main).map(|m| m.expose_phrase().to_owned());
            assert_eq!(a, b);
            let phrase = a.unwrap_or_default();
            assert_eq!(phrase.split_whitespace().count(), 12);
            assert_ne!(phrase, main);
            assert!(seed_from_mnemonic(&phrase).is_ok(), "valid BIP-39");
        }
        assert_ne!(
            derive_ecash_mnemonic(ABANDON_12).map(|m| m.expose_phrase().to_owned()),
            derive_ecash_mnemonic(ZOO_24).map(|m| m.expose_phrase().to_owned()),
        );
    }

    #[test]
    fn rejects_invalid_main_phrases_without_echoing_them() {
        for bad in [
            "",
            "abandon",
            "abandon abandon abandon abandon abandon abandon \
                    abandon abandon abandon abandon abandon abandon",
        ] {
            match derive_ecash_mnemonic(bad) {
                Ok(_) => unreachable!("accepted an invalid phrase"),
                Err(e) => assert!(!e.to_string().contains("abandon"), "{e}"),
            }
        }
    }

    #[tokio::test]
    async fn nostr_key_is_the_lightning_address_key() {
        use nostr_sdk::ToBech32;
        let ecash = match derive_ecash_mnemonic(ABANDON_12) {
            Ok(m) => m,
            Err(e) => unreachable!("derive failed: {e}"),
        };
        let hex = match derive_nostr_secret_hex(ecash.expose_phrase()) {
            Ok(h) => h,
            Err(e) => unreachable!("nostr derive failed: {e}"),
        };
        assert_eq!(hex.len(), 64);
        let keys = match nostr_sdk::Keys::parse(hex.as_str()) {
            Ok(k) => k,
            Err(e) => unreachable!("bad key: {e}"),
        };
        let npub = keys.public_key().to_bech32().unwrap_or_default();

        let wallet = match crate::SabiCashu::from_mnemonic(
            ":memory:",
            crate::DEFAULT_MINT_URL,
            ecash.expose_phrase(),
            &[crate::DEFAULT_MINT_URL],
        )
        .await
        {
            Ok(w) => w,
            Err(e) => unreachable!("open failed: {e}"),
        };
        assert_eq!(
            wallet.lightning_address().ok(),
            Some(format!("{npub}@npubx.cash"))
        );
    }
}
