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
use std::pin::Pin;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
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
    let (router, _hold) = mint_router(payment_delay_secs).await;
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0")
        .await
        .expect("bind");
    let addr = listener.local_addr().expect("addr");
    tokio::spawn(async move {
        axum::serve(listener, router).await.expect("serve");
    });
    format!("http://{addr}")
}

/// The fake Lightning backend, except that while `hold` is set every
/// outgoing payment it is asked about is reported as still in flight. That
/// is how a real node looks while a payment is routing, and the stock fake
/// cannot keep a payment pending: the mint re-checks a pending result at
/// once and the fake answers with the final state.
struct HeldPayments {
    inner: FakeWallet,
    hold: Arc<AtomicBool>,
}

#[async_trait::async_trait]
impl cdk::cdk_payment::MintPayment for HeldPayments {
    type Err = cdk::cdk_payment::Error;

    async fn get_settings(&self) -> Result<cdk::cdk_payment::SettingsResponse, Self::Err> {
        self.inner.get_settings().await
    }

    async fn create_incoming_payment_request(
        &self,
        options: cdk::cdk_payment::IncomingPaymentOptions,
    ) -> Result<cdk::cdk_payment::CreateIncomingPaymentResponse, Self::Err> {
        self.inner.create_incoming_payment_request(options).await
    }

    async fn get_payment_quote(
        &self,
        unit: &CurrencyUnit,
        options: cdk::cdk_payment::OutgoingPaymentOptions,
    ) -> Result<cdk::cdk_payment::PaymentQuoteResponse, Self::Err> {
        self.inner.get_payment_quote(unit, options).await
    }

    async fn make_payment(
        &self,
        unit: &CurrencyUnit,
        options: cdk::cdk_payment::OutgoingPaymentOptions,
    ) -> Result<cdk::cdk_payment::MakePaymentResponse, Self::Err> {
        let mut response = self.inner.make_payment(unit, options).await?;
        if self.hold.load(Ordering::SeqCst) {
            response.status = cdk::nuts::MeltQuoteState::Pending;
        }
        Ok(response)
    }

    async fn wait_payment_event(
        &self,
    ) -> Result<Pin<Box<dyn cdk::Stream<Item = cdk::cdk_payment::Event> + Send>>, Self::Err> {
        self.inner.wait_payment_event().await
    }

    fn is_payment_event_stream_active(&self) -> bool {
        self.inner.is_payment_event_stream_active()
    }

    fn cancel_payment_event_stream(&self) {
        self.inner.cancel_payment_event_stream()
    }

    async fn check_incoming_payment_status(
        &self,
        id: &cdk::cdk_payment::PaymentIdentifier,
    ) -> Result<Vec<cdk::cdk_payment::WaitPaymentResponse>, Self::Err> {
        self.inner.check_incoming_payment_status(id).await
    }

    async fn check_outgoing_payment(
        &self,
        id: &cdk::cdk_payment::PaymentIdentifier,
    ) -> Result<cdk::cdk_payment::MakePaymentResponse, Self::Err> {
        let mut response = self.inner.check_outgoing_payment(id).await?;
        if self.hold.load(Ordering::SeqCst) {
            response.status = cdk::nuts::MeltQuoteState::Pending;
        }
        Ok(response)
    }
}

/// Build the mint and its HTTP router (the router keeps the mint alive).
/// Setting the returned flag holds outgoing payments pending.
async fn mint_router(payment_delay_secs: u64) -> (axum::Router, Arc<AtomicBool>) {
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
    let hold = Arc::new(AtomicBool::new(false));
    let payments = HeldPayments {
        inner: fake_ln,
        hold: hold.clone(),
    };
    builder
        .add_payment_processor(
            CurrencyUnit::Sat,
            PaymentMethod::BOLT11,
            MintMeltLimits::new(1, 1_000_000),
            Arc::new(payments),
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
    let router = cdk_axum::create_mint_router(mint, vec!["bolt11".to_string()])
        .await
        .expect("router");
    (router, hold)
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
    assert!(
        err.is_some(),
        "a locked token must not redeem without its key"
    );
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

// ---------------------------------------------------------------------------
// Sako offline hardening: NUT-07 spent-state and reclaiming an unclaimed token.
// ---------------------------------------------------------------------------

/// Plain POST of a JSON body to the in-process mint.
async fn http_post(base: &str, path: &str, json: &str) -> String {
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    let addr = base.trim_start_matches("http://");
    let mut stream = tokio::net::TcpStream::connect(addr).await.expect("connect");
    let req = format!(
        "POST {path} HTTP/1.1\r\nHost: {addr}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{json}",
        json.len()
    );
    stream.write_all(req.as_bytes()).await.expect("write");
    let mut buf = Vec::new();
    stream.read_to_end(&mut buf).await.expect("read");
    let text = String::from_utf8(buf).expect("utf8");
    let body = text.split("\r\n\r\n").nth(1).expect("body").to_owned();
    let start = body.find('{').expect("json start");
    let end = body.rfind('}').expect("json end");
    body[start..=end].to_owned()
}

/// The Y (compressed hex) of every proof in a V4 token, as the Dart side
/// computes it: hash_to_curve of the secret text.
fn token_ys(token: &str) -> Vec<String> {
    use std::str::FromStr;
    match cdk::nuts::Token::from_str(token).expect("parse token") {
        cdk::nuts::Token::TokenV4(t) => t
            .token
            .iter()
            .flat_map(|k| k.proofs.iter())
            .map(|p| {
                cdk::dhke::hash_to_curve(p.secret.to_string().as_bytes())
                    .expect("hash_to_curve")
                    .to_string()
            })
            .collect(),
        _ => panic!("expected a V4 token"),
    }
}

async fn states_of(url: &str, ys: &[String]) -> Vec<String> {
    let body = serde_json::json!({ "Ys": ys }).to_string();
    let resp = http_post(url, "/v1/checkstate", &body).await;
    let v: serde_json::Value = serde_json::from_str(&resp).expect("json");
    ys.iter()
        .map(|y| {
            v["states"]
                .as_array()
                .expect("states")
                .iter()
                .find(|s| s["Y"].as_str().map(|x| x.eq_ignore_ascii_case(y)) == Some(true))
                .and_then(|s| s["state"].as_str())
                .unwrap_or("MISSING")
                .to_owned()
        })
        .collect()
}

/// NUT-07 says UNSPENT until someone claims, then SPENT; and the sender can
/// take an unclaimed token back by redeeming it into their own wallet.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn sender_sees_spent_state_and_can_reclaim_before_the_receiver() {
    let url = start_mint().await;
    let alice = wallet(&url, &ALICE_SEED).await;
    let carol = wallet(&url, &CAROL_SEED).await;
    fund(&alice, 1000).await;

    // 1. Sent, not claimed yet: the mint says UNSPENT.
    let token = alice.send_token(100).await.expect("send");
    let ys = token_ys(&token);
    assert!(!ys.is_empty());
    assert_eq!(alice.balance().await.unwrap(), 900);
    assert!(states_of(&url, &ys).await.iter().all(|s| s == "UNSPENT"));

    // 2. Alice takes it back (redeems her own token): balance is whole
    //    again, nothing is counted twice, and the proofs are now SPENT.
    let back = alice.receive_token(&token).await.expect("reclaim");
    assert_eq!(back, 100);
    assert_eq!(alice.balance().await.unwrap(), 1000);
    assert!(states_of(&url, &ys).await.iter().all(|s| s == "SPENT"));

    // 3. The race is lost for Carol: her claim fails.
    let err = carol.receive_token(&token).await.err();
    assert_eq!(code(err), Some(CashuErrorCode::TokenAlreadySpent));
    assert_eq!(carol.balance().await.unwrap(), 0);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_claimed_token_is_spent_and_cannot_be_reclaimed() {
    let url = start_mint().await;
    let alice = wallet(&url, &ALICE_SEED).await;
    let carol = wallet(&url, &CAROL_SEED).await;
    fund(&alice, 1000).await;

    let token = alice.send_token(100).await.expect("send");
    let ys = token_ys(&token);
    assert_eq!(carol.receive_token(&token).await.expect("claim"), 100);

    // The mint now says SPENT: that is how the sender sees "claimed".
    assert!(states_of(&url, &ys).await.iter().all(|s| s == "SPENT"));

    // Alice's reclaim loses the race and her balance stays 900.
    let err = alice.receive_token(&token).await.err();
    assert_eq!(code(err), Some(CashuErrorCode::TokenAlreadySpent));
    assert_eq!(alice.balance().await.unwrap(), 900);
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

// ---------------------------------------------------------------------------
// Crash recovery (issue #121): `recover()` settles operations that were
// interrupted, so ecash is not left stuck as reserved or pending.
// ---------------------------------------------------------------------------

/// A mint that can be taken offline and brought back on the same address
/// (same mint state).
struct MintServer {
    url: String,
    addr: std::net::SocketAddr,
    router: axum::Router,
    /// While set, the mint reports outgoing payments as still in flight.
    hold: Arc<AtomicBool>,
    task: Option<tokio::task::JoinHandle<()>>,
}

impl MintServer {
    async fn start() -> Self {
        let (router, hold) = mint_router(0).await;
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0")
            .await
            .expect("bind");
        let addr = listener.local_addr().expect("addr");
        let mut server = MintServer {
            url: format!("http://{addr}"),
            addr,
            router,
            hold,
            task: None,
        };
        server.serve(listener);
        server
    }

    fn serve(&mut self, listener: tokio::net::TcpListener) {
        let router = self.router.clone();
        self.task = Some(tokio::spawn(async move {
            let _ = axum::serve(listener, router).await;
        }));
    }

    fn hold_payments(&self, on: bool) {
        self.hold.store(on, Ordering::SeqCst);
    }

    async fn stop(&mut self) {
        if let Some(task) = self.task.take() {
            task.abort();
            let _ = task.await;
        }
    }

    async fn restart(&mut self) {
        let listener = tokio::net::TcpListener::bind(self.addr)
            .await
            .expect("rebind");
        self.serve(listener);
    }
}

fn temp_db(name: &str) -> (std::path::PathBuf, String) {
    let dir = std::env::temp_dir().join(format!(
        "sabi-cashu-{name}-{}-{}",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos()
    ));
    std::fs::create_dir_all(&dir).unwrap();
    let db = dir.join("wallet.sqlite").to_str().unwrap().to_owned();
    (dir, db)
}

/// A plain CDK wallet on the same database and seed as a `SabiCashu`, to
/// leave an operation half done the way a killed app would.
async fn raw_cdk_wallet(db: &str, mint_url: &str, seed: [u8; 64]) -> cdk::wallet::Wallet {
    use std::str::FromStr;
    let store = cdk_sqlite::WalletSqliteDatabase::new(db).await.expect("db");
    cdk::wallet::WalletBuilder::new()
        .mint_url(cdk::mint_url::MintUrl::from_str(mint_url).unwrap())
        .unit(CurrencyUnit::Sat)
        .localstore(Arc::new(store))
        .seed(seed)
        .build()
        .expect("raw wallet")
}

/// An invoice the fake Lightning backend settles as `then` (once the mint
/// stops holding payments, see [`MintServer::hold_payments`]).
fn invoice_ending(sats: u64, then: cdk::nuts::MeltQuoteState) -> String {
    let desc = cdk_fake_wallet::FakeInvoiceDescription {
        pay_invoice_state: then,
        check_payment_state: then,
        pay_err: false,
        check_err: false,
    };
    cdk_fake_wallet::create_fake_invoice(sats * 1000, serde_json::to_string(&desc).unwrap())
        .to_string()
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn recover_releases_ecash_reserved_by_an_interrupted_send() {
    let url = start_mint().await;
    let (dir, db) = temp_db("send");
    let alice = wallet_at(&db, &url, &ALICE_SEED).await;
    assert_eq!(fund(&alice, 100).await, 100);

    // The app is killed after the proofs are reserved, before the token is
    // made: the prepared send is never confirmed or cancelled.
    let raw = raw_cdk_wallet(&db, &url, ALICE_SEED).await;
    let prepared = raw
        .prepare_send(cdk::Amount::from(40), cdk::wallet::SendOptions::default())
        .await
        .expect("prepare send");
    drop(prepared);
    drop(raw);
    drop(alice);

    // Next start: the reserved ecash is not spendable, and is not lost.
    let alice = wallet_at(&db, &url, &ALICE_SEED).await;
    let before = alice.balances().await.unwrap();
    assert!(before.reserved_sats > 0, "{before:?}");
    assert!(before.spendable_sats < 100, "{before:?}");
    assert_eq!(before.spendable_sats + before.unsettled_sats(), 100);

    let report = alice.recover().await.expect("recover");
    assert!(report.compensated >= 1, "{report:?}");
    let after = alice.balances().await.unwrap();
    assert_eq!(after.spendable_sats, 100, "{after:?}");
    assert_eq!(after.unsettled_sats(), 0, "{after:?}");
    // Nothing left to do on a second run.
    assert_eq!(
        alice.recover().await.unwrap(),
        sabi_cashu::RecoveryReport::default()
    );
    let _ = std::fs::remove_dir_all(&dir);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn recover_settles_a_pending_melt_as_paid_or_failed() {
    use cdk::nuts::MeltQuoteState as S;
    use sabi_cashu::MeltState;

    for (then, paid) in [(S::Paid, true), (S::Failed, false)] {
        let mint = MintServer::start().await;
        let url = mint.url.clone();
        let (dir, db) = temp_db("melt");
        let alice = wallet_at(&db, &url, &ALICE_SEED).await;
        assert_eq!(fund(&alice, 100).await, 100);

        let quote = alice
            .melt_quote(&invoice_ending(50, then))
            .await
            .expect("melt quote");
        mint.hold_payments(true);
        let result = alice.melt(&quote.id).await.expect("melt");
        assert!(!result.paid, "mint reports the payment as pending");
        let pending = alice.balances().await.unwrap();
        assert!(pending.unsettled_sats() >= 50, "{pending:?}");
        drop(alice);

        // While the payment is still routing, recovery leaves it alone.
        let alice = wallet_at(&db, &url, &ALICE_SEED).await;
        let report = alice.recover().await.expect("recover while routing");
        assert_eq!(report.failed, 0, "{report:?}");
        assert!(alice.balances().await.unwrap().unsettled_sats() >= 50);
        // The local quote still says "unpaid", but the melt is in flight:
        // it must be reported as pending, never as not paid.
        assert_eq!(
            alice.melt_status(&quote.id).await.unwrap().state,
            MeltState::Pending
        );
        drop(alice);

        // Next start, payment settled: recovery asks the mint and settles it.
        mint.hold_payments(false);
        let alice = wallet_at(&db, &url, &ALICE_SEED).await;
        let report = alice.recover().await.expect("recover");
        assert_eq!(report.failed, 0, "{report:?}");
        let after = alice.balances().await.unwrap();
        assert_eq!(after.unsettled_sats(), 0, "{after:?}");
        let status = alice.melt_status(&quote.id).await.expect("status");
        if paid {
            assert_eq!(status.state, MeltState::Paid);
            assert!(report.recovered >= 1, "{report:?}");
            assert!(after.spendable_sats <= 50, "{after:?}");
            assert!(
                after.spendable_sats >= 50 - quote.fee_reserve_sats,
                "{after:?}"
            );
        } else {
            assert!(
                matches!(status.state, MeltState::Failed | MeltState::Unpaid),
                "{status:?}"
            );
            assert!(report.compensated >= 1, "{report:?}");
            assert_eq!(after.spendable_sats, 100, "ecash returned: {after:?}");
        }
        let _ = std::fs::remove_dir_all(&dir);
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn recover_with_the_mint_offline_waits_and_succeeds_later() {
    let mut mint = MintServer::start().await;
    let url = mint.url.clone();
    let (dir, db) = temp_db("offline");
    let alice = wallet_at(&db, &url, &ALICE_SEED).await;
    assert_eq!(fund(&alice, 100).await, 100);
    let quote = alice
        .melt_quote(&invoice_ending(30, cdk::nuts::MeltQuoteState::Paid))
        .await
        .unwrap();
    mint.hold_payments(true);
    assert!(!alice.melt(&quote.id).await.unwrap().paid);
    drop(alice);

    // Offline: opening still works (it never contacts the mint) and the
    // pending ecash stays pending instead of being guessed.
    mint.stop().await;
    let alice = wallet_at(&db, &url, &ALICE_SEED).await;
    match alice.recover().await {
        Ok(r) => assert!(r.skipped + r.failed >= 1, "{r:?}"),
        Err(e) => assert!(matches!(e, CashuError::Network { .. }), "{e:?}"),
    }
    let offline = alice.balances().await.unwrap();
    assert!(offline.unsettled_sats() >= 30, "{offline:?}");

    // Back online, payment done: the next run settles it.
    mint.hold_payments(false);
    mint.restart().await;
    alice.recover().await.expect("recover online");
    let after = alice.balances().await.unwrap();
    assert_eq!(after.unsettled_sats(), 0, "{after:?}");
    assert_eq!(
        alice.melt_status(&quote.id).await.unwrap().state,
        sabi_cashu::MeltState::Paid
    );
    let _ = std::fs::remove_dir_all(&dir);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn recover_settles_a_melt_cut_off_mid_request() {
    let url = start_mint_with_delay(2).await;
    let (dir, db) = temp_db("cutoff");
    let alice = wallet_at(&db, &url, &ALICE_SEED).await;
    assert_eq!(fund(&alice, 100).await, 100);
    let invoice = cdk_fake_wallet::create_fake_invoice(40_000, "cut off".to_string());
    let quote = alice.melt_quote(&invoice.to_string()).await.unwrap();

    // The app dies while the mint is still paying (the fake backend waits
    // 2 s): the melt call is dropped half way.
    // The mint may answer "pending" before the cut (async melt); then the
    // payment is still in flight when the app dies, which is the same case.
    let cut = tokio::time::timeout(Duration::from_millis(300), alice.melt(&quote.id)).await;
    if let Ok(result) = cut {
        assert!(!result.unwrap().paid, "the fake backend takes 2 s to pay");
    }
    drop(alice);

    let alice = wallet_at(&db, &url, &ALICE_SEED).await;
    let mut settled = false;
    for _ in 0..30 {
        let _ = alice.recover().await;
        if alice.balances().await.unwrap().unsettled_sats() == 0 {
            settled = true;
            break;
        }
        tokio::time::sleep(Duration::from_millis(250)).await;
    }
    assert!(settled, "ecash still stuck: {:?}", alice.balances().await);
    // Either the mint paid (balance down by 40 + fee) or it never took the
    // melt (all 100 back). Never in between, never silently lost.
    let spendable = alice.balance().await.unwrap();
    let state = alice.melt_status(&quote.id).await.map(|s| s.state);
    match state {
        Ok(sabi_cashu::MeltState::Paid) => {
            assert!(spendable <= 60 && spendable >= 60 - quote.fee_reserve_sats);
        }
        _ => assert_eq!(spendable, 100, "{state:?}"),
    }
    let _ = std::fs::remove_dir_all(&dir);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn move_all_to_moves_ecash_to_another_seed_at_the_same_mint() {
    let url = start_mint().await;
    let url_b = start_mint().await;
    let legacy = wallet(&url, &ALICE_SEED).await;
    let derived = wallet(&url, &BOB_SEED).await;
    let other_mint = wallet(&url_b, &BOB_SEED).await;

    // Nothing to move yet.
    assert_eq!(legacy.move_all_to(&derived).await.expect("empty move"), 0);

    fund(&legacy, 300).await;
    assert!(
        legacy.move_all_to(&other_mint).await.is_err(),
        "other mint refused"
    );

    let moved = legacy.move_all_to(&derived).await.expect("move");
    assert!(moved > 0 && moved <= 300, "moved {moved}");
    assert_eq!(legacy.balance().await.expect("balance"), 0);
    assert_eq!(derived.balance().await.expect("balance"), moved);

    // Moving again is a no-op.
    assert_eq!(legacy.move_all_to(&derived).await.expect("again"), 0);
    assert_eq!(derived.balance().await.expect("balance"), moved);
}
