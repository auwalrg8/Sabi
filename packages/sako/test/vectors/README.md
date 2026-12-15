# Test vectors

Everything here is **synthetic**. No file in this directory contains a real
or spendable Cashu token, a mnemonic or a key that controls value.

## `cdk_synthetic_tokens.json`

21 Cashu V4 tokens built from **random** secrets, random valid secp256k1
points as signatures (`C`) and random DLEQ scalars, then encoded by
**CDK 0.18.7** itself (`cashu` crate, `TokenV4::to_string`). No mint ever
signed these proofs, so no mint will accept them.

- `origin: synthetic; test-mint-shaped` vectors use the real test mint's URL
  (`https://testnut.cashudevkit.org`) and active keyset id
  (`00163d7a87ffcd92`) with the same proof counts as the real week 1 tokens.
  Their `cashuB` lengths are identical to the real ones in
  `docs/SAKO_SPEC.md` Appendix A (a test checks this), which shows the
  structure matches. They are still random data. The real test-mint tokens
  from week 1 were never written to disk or committed.
- `example_*` vectors cover a memo, a non-GSM (emoji) memo, two keysets and an
  `http://` mint.
- `testmint_shaped_p2pk_*` vectors are P2PK-locked (NUT-11 secret, no tags) to
  a random key: today they go through the raw fallback.
- Each vector stores `cashu_body`, the token **without its 6-character
  `cashuB` prefix**, so the repository secret scan
  (`cashuB[A-Za-z0-9_-]{40,}`) stays meaningful for real tokens. Tests prepend
  the prefix.
- `expect` holds the exact Sako output (frames, sizes, SMS segments) for
  transfer id `TEST`, in single and parts mode, with and without DLEQ. These
  are regression vectors produced by this package; their independent parts are
  the CDK-encoded inputs and the exact-round-trip checks.

Regenerate:

```bash
cd tool/cdk_vectors && cargo run --release --bin sako_cdk_vectors > /tmp/cdk.json
cd ../.. && dart run tool/make_vectors.dart /tmp/cdk.json
```

The generator uses a fixed seed. Only the P2PK cases change between runs:
CDK draws their NUT-10 nonce from the OS RNG. Interop check (CDK must decode
every Sako output with identical proofs):

```bash
dart run tool/interop_pairs.dart /tmp/pairs.txt
cd tool/cdk_vectors && cargo run --release --bin check -- /tmp/pairs.txt
```

Result on 15 Dec 2026: 21/21.

## `gsm7_reference.json`

Hand-written GSM-7 / UCS-2 segment counts (160/153 septets, 70/67 UCS-2
units, extension characters and surrogate pairs never split). Each case
concatenates its `parts`, each part repeating `text` `count` times.
