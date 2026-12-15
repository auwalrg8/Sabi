// Dev-only interop check: every line of the input file holds an original
// SYNTHETIC token and the token Sako returned for it (DLEQ stripped),
// separated by a space. CDK must decode both with identical proofs.
// Usage: cargo run --release --bin check -- <pairs.txt>
use cdk::nuts::nut00::token::TokenV4;
use std::str::FromStr;

fn main() {
    let path = std::env::args().nth(1).expect("usage: check <pairs.txt>");
    let data = std::fs::read_to_string(path).unwrap();
    let (mut ok, mut n) = (0, 0);
    for line in data.lines() {
        let mut it = line.split(' ');
        let (orig, back) = (it.next().unwrap(), it.next().unwrap());
        n += 1;
        let a = TokenV4::from_str(orig).expect("original must decode");
        let b = TokenV4::from_str(back).expect("Sako output must decode in CDK");
        let same = a.mint_url == b.mint_url
            && a.unit == b.unit
            && a.memo == b.memo
            && a.token.len() == b.token.len()
            && a.token.iter().zip(b.token.iter()).all(|(x, y)| {
                x.keyset_id == y.keyset_id
                    && x.proofs.len() == y.proofs.len()
                    && x.proofs.iter().zip(y.proofs.iter()).all(|(p, q)| {
                        p.amount == q.amount
                            && p.secret == q.secret
                            && p.c == q.c
                            && p.witness == q.witness
                            && q.dleq.is_none()
                    })
            });
        if same {
            ok += 1
        } else {
            println!("MISMATCH on line {n}")
        }
    }
    println!("{ok}/{n} Sako outputs decode in CDK with identical proofs (DLEQ removed)");
    if ok != n {
        std::process::exit(1);
    }
}
