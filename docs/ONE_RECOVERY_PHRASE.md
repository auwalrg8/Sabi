# One recovery phrase: security review

Status: **approved by Auwal, 31 Dec 2026**. Implemented in the
`feat/one-recovery-phrase` PR.

This document is the written security review that `docs/SAKO_SPEC.md`
(section 12 point 12, A4) and `docs/CASHU_PLAN.md` require before the
ecash seed is derived from the main wallet backup. It replaces the week-1
rule that the ecash seed is a separate random phrase.

## Problem

Until now each user had three separate secrets:

| Secret | Created | Backed up by |
|---|---|---|
| Main wallet phrase (Breez Spark, 12 words) | when the wallet is created | the main recovery phrase |
| Ecash phrase (12 words, random) | when Ecash is first used | its own backup quiz |
| Nostr key (random) | by hand, in Profile | the nsec, saved by the user |

Most people do not back up three things. Losing the ecash phrase loses the
ecash and the Lightning address (`<npub>@npubx.cash`, whose key comes from
the ecash seed). Losing the Nostr key loses the identity and its followers.

## Design

```
main phrase (12 or 24 words; the only backup)
 └─ BIP-85, application BIP39, English, 12 words, index 0
     path m/83696968'/39'/0'/12'/0'
     → ecash phrase (12 words) → CDK wallet seed (BIP-39, empty passphrase)
        └─ NIP-06, path m/44'/1237'/0'/0/0 of the ecash seed
           → Nostr key = NpubCash key → npub…@npubx.cash
```

- `rust/sabi_cashu/src/derive.rs` implements both steps: `derive_ecash_mnemonic`
  and `derive_nostr_secret_hex`.
- It is checked against the BIP-85 test vector ("girl mad pet galaxy …").
- A test checks that the derived Nostr key's npub is the Lightning address npub.

## Why this is safe

1. **One-way.** BIP-85 takes a hardened BIP-32 child of the master key and runs
   it through HMAC-SHA512 with a fixed key (`bip-entropy-from-k`). Recovering
   the master seed from the child entropy means inverting HMAC-SHA512 and
   hardened derivation. So a leaked ecash phrase, a leaked Nostr key or a
   compromised mint reveals **nothing** about the main phrase or the main
   wallet's funds. This keeps the isolation the separate random phrase gave.
2. **The main seed never reaches CDK or the Nostr code.** Only the 12-word
   child phrase is stored in the ecash seed store (`sabi_ecash_beta_mnemonic_v1`),
   and only the Nostr child key is stored under `nostr_*`, exactly as before.
   The derivation runs once in Rust and its intermediate secrets are zeroized.
3. **Standard and portable.** BIP-85 and NIP-06 are published standards with
   several implementations (Coldcard, SeedSigner, Sparrow; most Nostr clients
   import NIP-06). A user can re-derive their ecash words with other tools.
4. **No new storage of the main phrase.** The main phrase is read from where it
   already lives (encrypted Hive box and secure storage) to derive, then
   discarded.

## What changes for risk

- **Single point of failure.** Anyone who gets the main phrase now also gets
  the ecash and the Nostr identity. But the main phrase already controls the
  most valuable funds, ecash is capped, and an attacker holding the main
  phrase gains little beyond what they already have. We accept this.
- **The Nostr key is hot.** It signs often, and is held in secure storage like
  before. Point 1 means its compromise does not reach the main funds.
- **Index is fixed at 0.** A future need for a second ecash wallet uses index 1;
  index 0 must never change, or users lose their ecash and address.

## Existing wallets

- **Ecash.** A wallet that already has a random ecash phrase keeps working with
  it. Ecash offers **"Use one recovery phrase"**, which does three things:
  1. Saves the old phrase under `sabi_ecash_legacy_mnemonic_v1`, and its wallet
     id, before changing anything.
  2. Switches the ecash wallet to the derived phrase, with a new wallet file.
  3. Moves all ecash at every mint from the old seed to the new one, in one swap
     per mint (`SabiCashu::move_all_to`), and claims anything still paid to the
     old Lightning address.

  The sweep runs again at every start while the old phrase is kept, so a crash
  or an offline mint only delays it. When the old wallet is empty at every mint,
  the old phrase is deleted. A crash between a swap and saving is covered by a
  NUT-09 restore of the new seed.
- **Nostr.** An existing Nostr key is never replaced. Wallets with no Nostr key
  get the derived one automatically.
- **Imported identities.** A user can still import their own nsec. That key is
  not covered by the recovery phrase; the backup screen says so.

## Restore

Entering the main phrase on a new phone restores:

- the Bitcoin wallet (Breez)
- the ecash, through a NUT-09 restore at each mint in the list
- the Nostr identity and the Lightning address

It does not restore a Nostr key that was imported rather than derived.
