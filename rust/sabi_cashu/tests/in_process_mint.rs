//! End-to-end tests against a real CDK mint running in this process.
//!
//! The mint is `cdk::Mint` with the `cdk-fake-wallet` Lightning backend
//! (invoices are "paid" automatically, outgoing payments succeed) and an
//! in-memory SQLite database, served over HTTP on 127.0.0.1 by `cdk-axum`.
//! The wallets under test are plain `SabiCashu` instances using the public
//! API only, talking HTTP to that mint exactly as they would in production.
//!
//! No external network access is needed.
//!
//! The local mint is not allow-listed, so this file needs the
//! `unlisted-mints` feature (`required-features` in Cargo.toml); run it with
//! `cargo test --all-features`.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

use std::collections::{HashMap, HashSet};
use std::sync::Arc;
use std::time::Duration;

use cdk::mint::{MintBuilder, MintMeltLimits};
use cdk::nuts::{CurrencyUnit, PaymentMethod};
use cdk::types::FeeReserve;
use cdk_fake_wallet::FakeWallet;
use sabi_cashu::{CashuError, CashuErrorCode, MintQuoteState, SabiCashu};

const MINT_SEED: [u8; 64] = [42u8; 64];
const ALICE_SEED: [u8; 64] = [1u8; 64];
const BOB_SEED: [u8; 64] = [2u8; 64];
const CAROL_SEED: [u8; 64] = [3u8; 64];

/// Start a mint with the fake Lightning backend and return its base URL.
async fn start_mint() -> String {
    start_mint_with_delay(0).await
}

/// Like [`start_mint`], but the fake backend waits `payment_delay_secs`
/// before reporting an invoice as paid (and before paying outgoing ones).
async fn start_mint_with_delay(payment_delay_secs: u64) -> String {
    let db = Arc::new(cdk_sqlite::mint::memory::empty().await.expect("mint db"));

    let mut builder = MintBuilder::new(db.clone());
    let fake_ln = FakeWallet::new(
        FeeReserve {
            min_fee_reserve: 1.into(),
            percent_fee_reserve: 0.01,
        },
        HashMap::new(),
        HashSet::new(),
        payment_delay_secs,
        CurrencyUnit::Sat,
    );
    builder
        .add_payment_processor(
            CurrencyUnit::Sat,
            PaymentMethod::BOLT11,
            MintMeltLimits::new(1, 1_000_000),
            Arc::new(fake_ln),
        )
        .await
        .expect("payment processor");

    let mint = builder
        .build_with_seed(db, &MINT_SEED)
        .await
        .expect("build mint");
    let mint = Arc::new(mint);
    mint.start().await.expect("start mint");

    // cdk-axum only mounts quote/mint/melt routes for the methods listed here.
    let router = cdk_axum::create_mint_router(mint.clone(), vec!["bolt11".to_string()])
        .await
        .expect("router");
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0")
        .await
        .expect("bind");
    let addr = listener.local_addr().expect("addr");
    tokio::spawn(async move {
        // Keep the mint alive for the whole test.
        let _mint = mint;
        axum::serve(listener, router).await.expect("serve");
    });

    format!("http://{addr}")
}

/// The local mint is not in the allow-list, so open the wallet through the
/// `unlisted-mints` test-only constructor.
async fn wallet(mint_url: &str, seed: &[u8]) -> SabiCashu {
    SabiCashu::new_unlisted(":memory:", mint_url, seed)
        .await
        .expect("open wallet")
}

#[tokio::test]
async fn allow_listed_constructor_refuses_the_local_mint() {
    let url = start_mint().await;
    // Even when the caller lists it: plain-http mints never match.
    let err = SabiCashu::new(":memory:", &url, &ALICE_SEED, &[url.as_str()])
        .await
        .err();
    assert!(
        matches!(err, Some(CashuError::MintNotAllowed { .. })),
        "{err:?}"
    );
}

/// mint_quote -> wait until paid -> mint. Returns the minted amount.
async fn fund(w: &SabiCashu, amount: u64) -> u64 {
    let quote = w.mint_quote(amount).await.expect("mint quote");
    assert_eq!(quote.amount_sats, amount);
    assert!(quote.request.starts_with("ln"), "bolt11 expected");

    let mut state = quote.state;
    for _ in 0..100 {
        if state == MintQuoteState::Paid {
            break;
        }
        tokio::time::sleep(Duration::from_millis(100)).await;
        state = w.check_mint_quote(&quote.id).await.expect("check").state;
    }
    assert_eq!(state, MintQuoteState::Paid, "fake backend never paid quote");

    let minted = w.mint(&quote.id).await.expect("mint");

    // Quote is now spent.
    let after = w.check_mint_quote(&quote.id).await.expect("check");
    assert_eq!(after.state, MintQuoteState::Issued);
    let again = w.mint(&quote.id).await.err().and_then(|e| e.code());
    assert_eq!(again, Some(CashuErrorCode::QuoteAlreadyIssued));

    minted
}

fn code(err: Option<CashuError>) -> Option<CashuErrorCode> {
    err.and_then(|e| e.code())
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn mint_send_receive_double_spend_melt_restore() {
    let url = start_mint().await;
    let alice = wallet(&url, &ALICE_SEED).await;
    let bob = wallet(&url, &BOB_SEED).await;
    let carol = wallet(&url, &CAROL_SEED).await;

    // --- mint ---
    assert_eq!(alice.balance().await.unwrap(), 0);
    assert_eq!(fund(&alice, 1000).await, 1000);
    assert_eq!(alice.balance().await.unwrap(), 1000);

    // --- send -> receive (second wallet) ---
    let token = alice.send_token(300).await.expect("send");
    let summary = sabi_cashu::decode_token(&token, &[sabi_cashu::DEFAULT_MINT_URL])
        .expect("decode own token");
    assert_eq!(summary.amount_sats, 300);
    assert!(!summary.mint_allowed, "local test mint is not allow-listed");
    assert!(token.starts_with("cashuB"), "V4 token expected");
    assert_eq!(alice.balance().await.unwrap(), 700);

    assert_eq!(bob.receive_token(&token).await.expect("receive"), 300);
    assert_eq!(bob.balance().await.unwrap(), 300);

    // --- double spend is rejected by the mint ---
    assert_eq!(
        code(carol.receive_token(&token).await.err()),
        Some(CashuErrorCode::TokenAlreadySpent)
    );
    assert_eq!(carol.balance().await.unwrap(), 0);

    // --- insufficient balance ---
    assert_eq!(
        code(bob.send_token(10_000).await.err()),
        Some(CashuErrorCode::InsufficientBalance)
    );

    // --- melt ---
    let invoice = cdk_fake_wallet::create_fake_invoice(200_000, "sabi test".to_string());
    let quote = alice
        .melt_quote(&invoice.to_string())
        .await
        .expect("melt quote");
    assert_eq!(quote.amount_sats, 200);
    assert!(quote.fee_reserve_sats >= 1);

    let result = alice.melt(&quote.id).await.expect("melt");
    assert!(result.paid);
    assert_eq!(result.amount_sats, 200);
    assert!(result.fee_paid_sats <= quote.fee_reserve_sats);
    let alice_balance = alice.balance().await.unwrap();
    assert_eq!(alice_balance, 700 - 200 - result.fee_paid_sats);

    // Melting more than the balance fails cleanly.
    let big = cdk_fake_wallet::create_fake_invoice(5_000_000, "too big".to_string());
    let big_quote = bob.melt_quote(&big.to_string()).await.expect("quote");
    assert_eq!(
        code(bob.melt(&big_quote.id).await.err()),
        Some(CashuErrorCode::InsufficientBalance)
    );
    assert_eq!(bob.balance().await.unwrap(), 300);

    // --- restore from the same seed into a fresh database ---
    let alice_restored = wallet(&url, &ALICE_SEED).await;
    assert_eq!(alice_restored.balance().await.unwrap(), 0);
    let recovered = alice_restored.restore().await.expect("restore");
    assert_eq!(recovered, alice_balance);
    assert_eq!(alice_restored.balance().await.unwrap(), alice_balance);

    // Restored ecash is spendable.
    let token = alice_restored.send_token(50).await.expect("send restored");
    assert_eq!(carol.receive_token(&token).await.expect("receive"), 50);

    // Bob restores too (received ecash is also derived from his seed).
    let bob_restored = wallet(&url, &BOB_SEED).await;
    assert_eq!(bob_restored.restore().await.expect("restore"), 300);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn minting_an_unpaid_quote_is_quote_not_paid() {
    let url = start_mint_with_delay(3).await;
    let alice = wallet(&url, &ALICE_SEED).await;

    let quote = alice.mint_quote(64).await.expect("mint quote");
    assert_eq!(quote.state, MintQuoteState::Unpaid);
    assert_eq!(
        code(alice.mint(&quote.id).await.err()),
        Some(CashuErrorCode::QuoteNotPaid)
    );
    assert_eq!(alice.balance().await.unwrap(), 0);

    // Once the fake backend reports payment, the same quote mints.
    assert_eq!(fund_existing(&alice, &quote.id).await, 64);
}

/// Wait for an existing quote to be paid, then mint it.
async fn fund_existing(w: &SabiCashu, quote_id: &str) -> u64 {
    for _ in 0..100 {
        if w.check_mint_quote(quote_id).await.expect("check").state == MintQuoteState::Paid {
            return w.mint(quote_id).await.expect("mint");
        }
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    panic!("fake backend never paid quote");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn token_for_unknown_mint_is_rejected() {
    let url_a = start_mint().await;
    let url_b = start_mint().await;
    let alice = wallet(&url_a, &ALICE_SEED).await;
    let bob_other_mint = wallet(&url_b, &BOB_SEED).await;

    fund(&alice, 100).await;
    let token = alice.send_token(10).await.expect("send");
    assert_eq!(
        code(bob_other_mint.receive_token(&token).await.err()),
        Some(CashuErrorCode::InvalidToken)
    );
}

/// One seed, one database, two mints: each mint keeps its own proofs and
/// balance, a token from one is claimed through that mint's wallet, and a
/// restore of the shared seed finds the ecash at each mint separately.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn two_mints_share_one_seed_and_database() {
    let url_a = start_mint().await;
    let url_b = start_mint().await;
    let dir = std::env::temp_dir().join(format!(
        "sabi-cashu-multi-{}-{}",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos()
    ));
    std::fs::create_dir_all(&dir).unwrap();
    let db = dir.join("wallet.sqlite");
    let db = db.to_str().unwrap();

    let at_a = wallet_at(db, &url_a, &ALICE_SEED).await;
    let at_b = at_a.for_mint_unlisted(&url_b).expect("sibling");
    assert_eq!(fund(&at_a, 100).await, 100);
    assert_eq!(fund(&at_b, 40).await, 40);
    assert_eq!(at_a.balance().await.unwrap(), 100);
    assert_eq!(at_b.balance().await.unwrap(), 40);

    // Bob pays Alice at mint B; only her mint-B balance changes.
    let bob_b = wallet(&url_b, &BOB_SEED).await;
    fund(&bob_b, 30).await;
    let token = bob_b.send_token(25).await.unwrap();
    assert_eq!(
        code(at_a.receive_token(&token).await.err()),
        Some(CashuErrorCode::InvalidToken)
    );
    assert_eq!(at_b.receive_token(&token).await.unwrap(), 25);
    assert_eq!(at_b.balance().await.unwrap(), 65);
    assert_eq!(at_a.balance().await.unwrap(), 100);
    drop((at_a, at_b));

    // Reopening the same file sees both balances.
    let again_a = wallet_at(db, &url_a, &ALICE_SEED).await;
    let again_b = again_a.for_mint_unlisted(&url_b).unwrap();
    assert_eq!(again_a.balance().await.unwrap(), 100);
    assert_eq!(again_b.balance().await.unwrap(), 65);
    drop((again_a, again_b));

    // Restore into a fresh database, mint by mint.
    let fresh = dir.join("restored.sqlite");
    let r_a = wallet_at(fresh.to_str().unwrap(), &url_a, &ALICE_SEED).await;
    let r_b = r_a.for_mint_unlisted(&url_b).unwrap();
    assert_eq!(r_a.restore().await.unwrap(), 100);
    assert_eq!(r_b.restore().await.unwrap(), 65);
    assert_eq!(r_b.balance().await.unwrap(), 65);
    let _ = std::fs::remove_dir_all(&dir);
}

async fn wallet_at(db_path: &str, mint_url: &str, seed: &[u8]) -> SabiCashu {
    SabiCashu::new_unlisted(db_path, mint_url, seed)
        .await
        .expect("open wallet")
}


// ---------------------------------------------------------------------------
// Sako week 4: P2PK lock prototype and DLEQ test vectors.
// ---------------------------------------------------------------------------

/// Plain GET of the path from the in-process mint (no TLS, Connection: close).
async fn http_get(base: &str, path: &str) -> String {
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    let addr = base.trim_start_matches("http://");
    let mut stream = tokio::net::TcpStream::connect(addr).await.expect("connect");
    let req = format!("GET {path} HTTP/1.1\r\nHost: {addr}\r\nConnection: close\r\n\r\n");
    stream.write_all(req.as_bytes()).await.expect("write");
    let mut buf = Vec::new();
    stream.read_to_end(&mut buf).await.expect("read");
    let text = String::from_utf8(buf).expect("utf8");
    let body = text.split("\r\n\r\n").nth(1).expect("body").to_owned();
    // The mint may answer chunked: keep only the JSON object.
    let start = body.find('{').expect("json start");
    let end = body.rfind('}').expect("json end");
    body[start..=end].to_owned()
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn p2pk_locked_token_needs_the_receivers_key() {
    let url = start_mint().await;
    let alice = wallet(&url, &ALICE_SEED).await;
    let bob = wallet(&url, &BOB_SEED).await;
    let carol = wallet(&url, &CAROL_SEED).await;
    fund(&alice, 1000).await;

    // Carol is the intended receiver; her key pair exists only in this test.
    let secret = cdk::nuts::SecretKey::generate();
    let pubkey = secret.public_key().to_string();

    let plain = alice.send_token(100).await.expect("plain send");
    let locked = alice
        .send_token_locked(100, &pubkey)
        .await
        .expect("locked send");
    assert!(locked.starts_with("cashuB"));

    // Measured sizes (lengths only): the token text is never printed.
    println!(
        "SAKO_P2PK_SIZES amount=100 plain_chars={} locked_chars={}",
        plain.len(),
        locked.len()
    );

    // Bob does not hold the key: the mint refuses the swap.
    let err = bob.receive_token(&locked).await.err();
    assert!(err.is_some(), "a locked token must not redeem without its key");
    assert_eq!(bob.balance().await.unwrap(), 0);

    // Bob with the WRONG key fails too.
    let wrong = cdk::nuts::SecretKey::generate().to_secret_hex();
    assert!(bob.receive_token_with_key(&locked, &wrong).await.is_err());
    assert_eq!(bob.balance().await.unwrap(), 0);

    // Carol with the right key claims it.
    let got = carol
        .receive_token_with_key(&locked, &secret.to_secret_hex())
        .await
        .expect("holder redeems");
    assert_eq!(got, 100);
    assert_eq!(carol.balance().await.unwrap(), 100);

    // Same token twice: spent.
    assert!(
        carol
            .receive_token_with_key(&locked, &secret.to_secret_hex())
            .await
            .is_err()
    );
}

/// Writes DLEQ test vectors for the Dart verifier when SAKO_DLEQ_VECTORS_OUT
/// names a file. The mint is in-process and unbacked, so the tokens are
/// worth nothing; the cashuB prefix is left off so secret scans stay
/// meaningful.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn write_dleq_vectors_when_asked() {
    let Ok(out) = std::env::var("SAKO_DLEQ_VECTORS_OUT") else {
        return;
    };
    let url = start_mint().await;
    let alice = wallet(&url, &ALICE_SEED).await;
    fund(&alice, 5000).await;

    let keys = http_get(&url, "/v1/keys").await;
    let mut cases = Vec::new();
    for amount in [1u64, 100, 777] {
        let token = alice.send_token(amount).await.expect("send");
        let body = token.strip_prefix("cashuB").expect("V4").to_owned();
        cases.push(format!(
            r#"{{"name":"in-process mint, {amount} sat","amount":{amount},"token_without_prefix":"{body}"}}"#
        ));
    }
    let note = "Synthetic: tokens from an in-process CDK 0.18.7 mint with a fake Lightning backend. Worthless. Prefix cashuB removed.";
    let json = format!(
        r#"{{"_note":"{note}","mint":"{url}","keys_response":{keys},"cases":[{cases}]}}"#,
        cases = cases.join(",")
    ) + "\n";
    std::fs::write(out, json).expect("write vectors");
}
