// Dev-only generator for packages/sako/test/vectors: SYNTHETIC Cashu V4 tokens encoded by CDK 0.18.7.
// Secrets are random hex, C/DLEQ values are random valid secp256k1 points/scalars.
// No mint signed anything: these tokens are worth nothing anywhere.
// Deterministic (fixed seed) except the P2PK cases: CDK draws the NUT-10
// nonce from the OS RNG, so those bodies change per run (lengths do not).
// Usage: see packages/sako/test/vectors/README.md.
use cdk::mint_url::MintUrl;
use cdk::nuts::nut00::token::{TokenV4, TokenV4Token};
use cdk::nuts::nut12::ProofDleq;
use cdk::nuts::{CurrencyUnit, Id, Proof, PublicKey, SecretKey, SpendingConditions};
use cdk::secret::Secret;
use cdk::Amount;
use std::str::FromStr;

struct Rng(u64);
impl Rng {
    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9E3779B97F4A7C15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58476D1CE4E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D049BB133111EB);
        z ^ (z >> 31)
    }
    fn bytes32(&mut self) -> [u8; 32] {
        let mut b = [0u8; 32];
        for c in b.chunks_mut(8) {
            c.copy_from_slice(&self.next().to_le_bytes());
        }
        b[0] &= 0x7f;
        b[0] |= 1;
        b
    }
    fn sk(&mut self) -> SecretKey {
        SecretKey::from_slice(&self.bytes32()).unwrap()
    }
    fn pk(&mut self) -> PublicKey {
        self.sk().public_key()
    }
    fn hex(&mut self) -> String {
        self.bytes32().iter().map(|b| format!("{b:02x}")).collect()
    }
}

fn proofs(
    r: &mut Rng,
    id: &Id,
    amounts: &[u64],
    dleq: bool,
    p2pk: Option<PublicKey>,
) -> Vec<Proof> {
    amounts
        .iter()
        .map(|a| {
            let secret = match p2pk {
                None => Secret::new(r.hex()),
                Some(pk) => Secret::try_from(SpendingConditions::new_p2pk(pk, None)).unwrap(),
            };
            let mut p = Proof::new(Amount::from(*a), *id, secret, r.pk());
            if dleq {
                p.dleq = Some(ProofDleq::new(r.sk(), r.sk(), r.sk()));
            }
            p
        })
        .collect()
}

fn bits(n: u64) -> Vec<u64> {
    (0..64)
        .rev()
        .map(|i| 1u64 << i)
        .filter(|b| n & b != 0)
        .collect()
}

fn main() {
    let mut r = Rng(0x5A4B_4F31);
    let mut out = vec![];
    let ks_a = Id::from_str("00163d7a87ffcd92").unwrap();
    let ks_b = Id::from_str("009a1f293253e41e").unwrap();
    // (name, mint, groups[(keyset, amounts)], memo, dleq, p2pk)
    let mut cases: Vec<(String, &str, Vec<(Id, Vec<u64>)>, Option<&str>, bool, bool)> = vec![];
    for amt in [1u64, 10, 100, 1000, 5000] {
        for dleq in [false, true] {
            cases.push((
                format!(
                    "testmint_shaped_{amt}sat{}",
                    if dleq { "_dleq" } else { "" }
                ),
                "https://testnut.cashudevkit.org",
                vec![(ks_a, bits(amt))],
                None,
                dleq,
                false,
            ));
        }
    }
    // 5000 sats as 8 proofs, the shape week 1 actually measured
    let eight = vec![2048, 1024, 1024, 512, 256, 128, 4, 4];
    for dleq in [false, true] {
        cases.push((
            format!(
                "testmint_shaped_5000sat_8proofs{}",
                if dleq { "_dleq" } else { "" }
            ),
            "https://testnut.cashudevkit.org",
            vec![(ks_a, eight.clone())],
            None,
            dleq,
            false,
        ));
    }
    cases.push((
        "example_memo".into(),
        "https://mint.example.com",
        vec![(ks_a, bits(21))],
        Some("Thank you"),
        false,
        false,
    ));
    cases.push((
        "example_unicode_memo".into(),
        "https://mint.example.com",
        vec![(ks_a, bits(3))],
        Some("Na gode \u{1F64F}"),
        false,
        false,
    ));
    cases.push((
        "example_two_keysets".into(),
        "https://mint.example.com/path",
        vec![(ks_a, vec![8, 2]), (ks_b, vec![1])],
        None,
        false,
        false,
    ));
    cases.push((
        "example_http_mint".into(),
        "http://localhost:3338",
        vec![(ks_a, vec![64])],
        None,
        false,
        false,
    ));
    for n in [1u64, 2, 3, 6, 8] {
        cases.push((
            format!("testmint_shaped_p2pk_{n}proofs"),
            "https://testnut.cashudevkit.org",
            vec![(ks_a, (0..n).map(|i| 1u64 << i).collect())],
            None,
            false,
            true,
        ));
    }
    for (name, mint, groups, memo, dleq, p2pk) in cases {
        let lock = if p2pk { Some(r.pk()) } else { None };
        let token = TokenV4 {
            mint_url: MintUrl::from_str(mint).unwrap(),
            unit: CurrencyUnit::Sat,
            memo: memo.map(|m| m.to_string()),
            token: groups
                .iter()
                .map(|(id, amts)| TokenV4Token::new(*id, proofs(&mut r, id, amts, dleq, lock)))
                .collect(),
        };
        let s = token.to_string();
        let body = s.strip_prefix("cashuB").unwrap().to_string();
        let n: usize = groups.iter().map(|g| g.1.len()).sum();
        out.push(serde_json::json!({"name": name, "proofs": n, "dleq": dleq, "p2pk": p2pk, "cashuB_length": s.len(), "token_body": body}));
    }
    println!("{}", serde_json::to_string_pretty(&out).unwrap());
}
