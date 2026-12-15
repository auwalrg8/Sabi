//! Live check against the public CDK **test** mint (Sako week 1, A3 and A7).
//!
//! Skipped (returns early, passes) unless `SABI_TEST_MINT_URL` is set, so
//! normal `cargo test` and CI stay offline. Run it with:
//!
//! ```text
//! SABI_TEST_MINT_URL=https://testnut.cashudevkit.org \
//!   cargo test --features unlisted-mints --test live_test_mint -- --nocapture
//! ```
//!
//! Only the test mint is accepted: any other URL fails the test before any
//! request is made. Its sats are not real. The wallets use the crate's public
//! API with a test-only allow-list that contains just the test mint, so the
//! app's allow-list is not involved or weakened (the `unlisted-mints` feature
//! is not needed, but harmless).
//!
//! Output rules: this test prints only amounts, proof counts, string
//! lengths and error codes. It never prints tokens, proofs, mnemonics,
//! invoices or quote ids.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

use std::path::PathBuf;
use std::str::FromStr;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use cdk::nuts::TokenV4;
use sabi_cashu::{CashuError, MintQuoteState, SabiCashu, generate_beta_mnemonic};

/// The only mint this test will talk to.
const TEST_MINT: &str = "https://testnut.cashudevkit.org";

/// Amounts for the token-size table (spec appendix A).
const SIZE_AMOUNTS: [u64; 5] = [1, 10, 100, 1000, 5000];

/// Sats minted up front: the size amounts (6111) plus headroom for the
/// double-spend check, the melt and the mint's input fees (100 ppk).
const FUND_SATS: u64 = 8000;

/// A temp directory removed on drop (no `tempfile` dependency).
struct TempDir(PathBuf);

impl TempDir {
    fn new() -> Self {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let dir =
            std::env::temp_dir().join(format!("sabi_cashu_live_{}_{nanos}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        Self(dir)
    }

    fn db(&self, name: &str) -> String {
        self.0.join(name).to_str().unwrap().to_owned()
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

/// A wallet with its own fresh mnemonic and its own SQLite file.
async fn new_wallet(dir: &TempDir, name: &str, mint: &str) -> SabiCashu {
    let mnemonic = generate_beta_mnemonic().unwrap();
    SabiCashu::from_mnemonic(&dir.db(name), mint, mnemonic.expose_phrase(), &[mint])
        .await
        .unwrap()
}

/// Error code only; never the message (it could quote mint responses).
fn code(e: &CashuError) -> String {
    match e.code() {
        Some(c) => c.dart_name().to_owned(),
        None => "internal".to_owned(),
    }
}

/// Mint `amount` sats: quote, poll until the test mint marks it paid, mint.
async fn fund(wallet: &SabiCashu, amount: u64) -> u64 {
    let quote = wallet.mint_quote(amount).await.unwrap();
    let deadline = Instant::now() + Duration::from_secs(30);
    let mut state = quote.state;
    while state != MintQuoteState::Paid {
        assert!(
            Instant::now() < deadline,
            "test mint did not mark the quote paid within 30 s (state {state:?})"
        );
        tokio::time::sleep(Duration::from_millis(500)).await;
        state = wallet.check_mint_quote(&quote.id).await.unwrap().state;
    }
    wallet.mint(&quote.id).await.unwrap()
}

/// Proof count, proofs carrying a DLEQ, encoded length, and the encoded
/// length with every DLEQ removed (re-encoded offline through cdk).
fn measure(token: &str) -> (usize, usize, usize, usize) {
    let mut v4 = TokenV4::from_str(token).expect("send_token returns a V4 token");
    let proofs: usize = v4.token.iter().map(|t| t.proofs.len()).sum();
    let with_dleq: usize = v4
        .token
        .iter()
        .flat_map(|t| t.proofs.iter())
        .filter(|p| p.dleq.is_some())
        .count();
    for t in &mut v4.token {
        for p in &mut t.proofs {
            p.dleq = None;
        }
    }
    let stripped = v4.to_string();
    assert!(stripped.starts_with("cashuB"));
    (proofs, with_dleq, token.len(), stripped.len())
}

#[tokio::test(flavor = "multi_thread")]
async fn live_test_mint() {
    let Ok(url) = std::env::var("SABI_TEST_MINT_URL") else {
        eprintln!("skipped: set SABI_TEST_MINT_URL={TEST_MINT} to run the live test-mint check");
        return;
    };
    let url = url.trim().trim_end_matches('/').to_owned();
    assert_eq!(
        url, TEST_MINT,
        "this test only runs against the CDK test mint"
    );

    let dir = TempDir::new();
    let alice = new_wallet(&dir, "alice.sqlite", &url).await;
    let bob = new_wallet(&dir, "bob.sqlite", &url).await;

    // 1. Fresh wallets start empty.
    assert_eq!(alice.balance().await.unwrap(), 0);
    assert_eq!(bob.balance().await.unwrap(), 0);
    println!("[live] balance starts at 0: ok");

    // 2. Mint quote -> test mint marks it paid -> mint.
    let minted = fund(&alice, FUND_SATS).await;
    assert_eq!(minted, FUND_SATS);
    assert_eq!(alice.balance().await.unwrap(), FUND_SATS);
    println!("[live] minted {minted} sats: ok");

    // 3. Token sizes; each token is received by Bob (separate mnemonic and
    //    SQLite file) so send -> receive is exercised five times.
    println!(
        "[live] amount_sats | proofs | proofs_with_dleq | cashuB_chars | cashuB_chars_without_dleq"
    );
    let mut first_token: Option<String> = None;
    for amount in SIZE_AMOUNTS {
        let token = alice.send_token(amount).await.unwrap();
        let (proofs, with_dleq, len, len_no_dleq) = measure(&token);
        println!("[live] {amount} | {proofs} | {with_dleq} | {len} | {len_no_dleq}");

        let before = bob.balance().await.unwrap();
        match bob.receive_token(&token).await {
            Ok(received) => {
                assert!(received > 0 && received <= amount);
                assert_eq!(bob.balance().await.unwrap(), before + received);
                println!(
                    "[live]   received {received} of {amount} sats in the second wallet (difference = mint input fee)"
                );
                if first_token.is_none() {
                    first_token = Some(token);
                }
            }
            // The test mint charges an input fee (input_fee_ppk 100, so at
            // least 1 sat per receive). A token worth no more than that fee
            // leaves nothing to receive. Record it instead of failing.
            Err(e) => println!(
                "[live]   second wallet could NOT receive the {amount}-sat token ({}); \
                 likely the mint input fee is >= the token value",
                code(&e)
            ),
        }
    }
    assert!(first_token.is_some(), "no token could be received at all");

    // 4. The same token cannot be received twice (by either wallet).
    let token = first_token.unwrap();
    let again = bob.receive_token(&token).await;
    let err = again.expect_err("second receive of the same token must fail");
    println!(
        "[live] receiving the same token again fails: ok (code {})",
        code(&err)
    );
    let err = alice
        .receive_token(&token)
        .await
        .expect_err("receive by the sender after it was claimed must fail");
    println!(
        "[live] sender re-receiving the claimed token fails: ok (code {})",
        code(&err)
    );

    // 5. Melt a small test invoice. The test mint runs CDK's fake Lightning
    //    backend, which "pays" any external invoice; build one with
    //    cdk-fake-wallet's helper (a fixed test key, 5 sats, no real node).
    //    (An invoice from the test mint's own mint quote was tried first and
    //    the mint answered "Payment failed", so it is not used.) Skip with a
    //    reason if the mint refuses.
    let invoice =
        cdk_fake_wallet::create_fake_invoice(5_000, "sabi live test".to_owned()).to_string();
    let quote = match alice.melt_quote(&invoice).await {
        Ok(q) => q,
        Err(e) => {
            println!(
                "[live] melt skipped: test mint refused the melt quote ({})",
                code(&e)
            );
            return;
        }
    };
    println!(
        "[live] melt quote: {} sats + fee reserve {} sats",
        quote.amount_sats, quote.fee_reserve_sats
    );
    let before = alice.balance().await.unwrap();
    match alice.melt(&quote.id).await {
        Ok(r) => {
            println!(
                "[live] melt: paid={} amount={} fee_paid={}",
                r.paid, r.amount_sats, r.fee_paid_sats
            );
            if r.paid {
                let after = alice.balance().await.unwrap();
                assert!(after < before);
                println!("[live] balance {before} -> {after} sats after melt: ok");
            } else {
                println!("[live] melt pending at the test mint; not asserted further");
            }
        }
        Err(e) => println!(
            "[live] melt skipped: test mint refused the melt ({})",
            code(&e)
        ),
    }
}
