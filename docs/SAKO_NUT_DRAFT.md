# DRAFT: NUT-18 `sms` transport (Sako)

**Status: draft text for Auwal. Not posted, not proposed upstream, not reviewed by Cashu maintainers.** Written 15 Dec 2026 (Sako week 4). Posting to cashubtc/nuts, or opening any issue or PR, is week 6 and only with Auwal's OK.

Background: docs/SAKO_SPEC.md (sections 4, 6, 7), docs/SAKO_SEALING.md.

## 1. What it adds

NUT-18 payment requests list delivery transports in the `t` array. Today the defined types are `nostr` and `post`. This draft adds `sms`: the sender delivers the Cashu token to a phone number as one or more text messages, and the receiver pastes, taps or shares them into their wallet.

SMS carries no data connection and no app on the sender's side beyond a wallet that can make the text. That is the point: people with weak data or basic setups can still move ecash.

## 2. Transport entry

```
{ "t": "sms", "a": "<phone number>", "g": [["v", "1"]] }
```

- `t` (type): the string `sms`.
- `a` (target): the receiver's phone number in E.164 form (`+` and digits), for example `+234XXXXXXXXXX`. Wallets MUST NOT guess a country code.
- `g` (tags): optional. `["v","1"]` names the text format below.

A request MAY list `sms` together with other transports; a sender picks one it supports.

## 3. What the sender sends

The text is an ASCII-only (GSM 03.38 safe) string made of one or more messages:

```
SAKO1.<payload>.<fcs>                          one message
SAKO1.<id>.<i>.<n>.<chunk>.<fcs>               part i of n
```

- `payload` is the compact binary form of the `cashuB` token, base64url without padding. The compact form is lossless: the receiver rebuilds the exact token string.
- `fcs` is a checksum (CRC-16 per part, CRC-32 over the whole payload). It detects typing and copy errors. It is NOT a signature.
- Parts carry at most 153 characters so each fits one SMS segment even in a concatenated send.
- The reference description lives in the `sako` package README (packages/sako).

Wallets SHOULD show a short human line before the frame (for example the amount and who it is for) but receivers MUST ignore everything except the frame.

## 4. Locking (recommended)

If the request carries a NUT-10 `P2PK` condition (`nut10: { k: "P2PK", d: "<pubkey>" }`), the sender SHOULD lock the token to that key (NUT-11). A locked token is useless to anyone who reads or copies the SMS, because only the key holder can sign the swap. If the request has no lock key, the sender is sending a plain bearer token and MUST tell the user so.

## 5. Privacy and failure notes

- SMS is plaintext to carriers, to anyone with the phone unlocked, and to apps with SMS access. An unlocked token in a text is cash in an envelope.
- Delivery is not guaranteed and ordering is not guaranteed. The receiver reassembles by `id`, `i`, `n`; missing parts are reported by number.
- Carriers may convert long texts to MMS or split or rewrite them. The checksum catches changes; it cannot repair them.
- The token can be claimed by whoever gets it first (unlocked case). A sender cannot revoke it except by spending it back at the mint first.
- A receiver offline can keep the token and claim it when online. If the token still carries DLEQ proofs (NUT-12), the receiver can check offline that the mint signed it, using cached mint keys. That proves nothing about whether it was already spent.
- DLEQ proofs cost 128 characters per proof in the compact form, so senders strip them by default to save messages.

## 6. Relation to other NUTs

- NUT-16 (animated QR) and NUT-26 (bech32m requests) solve QR delivery; this does the same for text messages.
- NUT-18 defines the request and the transport array; this draft only adds a transport type.
- NUT-10 and NUT-11 give the lock. NUT-12 gives the offline signature check.

## 7. Explicitly NOT specified yet

- Any receiving-side automation (reading SMS in the background). Sako v1 uses no SMS permissions; the user taps, shares or pastes.
- Delivery receipts, retries or acknowledgements.
- A request-by-SMS flow (asking for a payment request over text).
- Other units than `sat`, and tokens with several keysets or non-V4 tokens (the reference codec sends those raw).
- Multi-recipient sends, memo handling, language of the human line.
- Whether the checksum belongs in the NUT or only in the reference format.
- Anything about a mint's role: the mint is not involved in delivery.

## 8. Open questions for Cashu maintainers

1. Is a transport type the right level, or should the text format be its own NUT?
2. Should `a` accept `sms:` URIs (RFC 5724) instead of bare numbers?
3. Is a human-readable prefix in frames acceptable, or should frames be bare?
4. Should the checksum be mandatory?

This text is a draft for discussion with Auwal only.
