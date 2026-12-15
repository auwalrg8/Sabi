# sako

**Sako** (Hausa *saƙo*, "message") puts a Cashu ecash token into a text
message and reads it back out. Version 0.1 is a pure-Dart core with:

- a lossless **compact codec** for `cashuB` (V4, CBOR) tokens, with a raw
  fallback for anything it cannot compact exactly;
- **GSM-7 helpers**: alphabet checks, septet counting, segment counting
  (160/153 and 70/67), UCS-2 fallback detection;
- **framing** into numbered, checksummed text frames, and a paste-tolerant
  **assembler** that takes frames in any order, with duplicates, damaged
  parts and stray parts from other messages.

No Flutter, no network, no files, no SMS permissions, no platform code and no
runtime dependencies (only `test` for development). Design spec:
[`docs/SAKO_SPEC.md`](../../docs/SAKO_SPEC.md); sealing decision:
[`docs/SAKO_SEALING.md`](../../docs/SAKO_SEALING.md).

> **Read this first.** Ecash is a bearer instrument, and an SMS is plaintext
> to the carrier, to anyone with access to either phone's message store, and
> to any app allowed to read SMS. Whoever claims a token at the mint first
> gets it. Ecash is also custodial: the mint holds the bitcoin. Send small
> amounts to numbers you trust, claim as soon as you are online, and revoke
> unclaimed tokens. Sako 0.1 sends **plain** tokens; locking to the receiver
> is planned (see the sealing doc).

Not published to pub.dev (`publish_to: none`). Lives in the Sabi Wallet repo
under `packages/sako` for now.

## Use

```dart
import 'package:sako/sako.dart';

// Send: one long message (default) or separate parts of <= 153 characters.
final msg = SakoEncoder().encodeToken(cashuBToken);
msg.frames;        // List<String>: text(s) to pre-fill in the SMS app
msg.segmentCount;  // SMS segments it costs ("this will be N texts")
msg.linkFor(Uri.parse('https://example.org/s')); // one-frame link (real domain pending)

final parts = SakoEncoder().encodeToken(
  cashuBToken,
  options: const SakoOptions(mode: SakoMode.parts),
);

// Receive: feed SMS bodies or a pasted block, any order, any number of times.
final asm = SakoAssembler();
final res = asm.add(pastedText);
res.errors;               // damaged part 2, part of another message, ...
asm.progress.missing;     // [3] -> "waiting for part 3 of 4"
if (asm.isComplete) {
  final token = asm.take() as SakoToken;
  wallet.receive(token.toCashuB());
}

// Several transfers at once (an app's inbox): find frames, group by transfer.
final scan = findSakoFrames(pastedText);
scan.frames;              // SakoFrame: transferId, index, total, text
scan.errors;              // damaged parts

// Or in one go: frames, a link, a raw cashuB/cashu: token, or a creq request.
final payload = SakoPayload.parse(text);

// GSM-7
Gsm7.isSafe('Na gode');      // true
Gsm7.isSafe('saƙo');         // false: ƙ forces UCS-2 (70 per SMS)
Gsm7.segments(someText);
```

Every public type's `toString()` hides token contents, and no exception
message contains token, proof or payload data. The package never logs.

## Decisions (week 2)

### Round trip: exact string

The receiver gets back **exactly** the string that was encoded, byte for
byte, including the base64 padding style (CDK pads, cashu-ts does not), the
`cashu:` prefix, key order and memo position. The encoder proves it before
using the compact form: it rebuilds the token from the compact bytes and
falls back to raw if the result differs in any way. With DLEQ stripped (the
default, below), "the string that was encoded" is exactly
`CashuTokens.stripDleq(input)`: the same token with every proof's `d` entry
removed and nothing else changed. A check against CDK 0.18.7 decoded all 21
stripped vector outputs with identical mint, unit, memo, keyset ids, amounts,
secrets and signatures.

### DLEQ: stripped by default

DLEQ proofs (NUT-12) let a receiver check offline that the mint signed a
proof, but only if they already cached that mint's keys, and they say
nothing about whether it was spent. They cost a lot: per proof, 108 CBOR
bytes (144 characters) in a `cashuB` string (measured, Appendix A) and 96
bytes (128 characters) in the compact form. CDK 0.18.7 puts them into every
sent token. So `SakoOptions.includeDleq` defaults to **false**; a "verifiable
offline" option can turn it on. Cost on the test-mint-shaped tokens below: 1
proof goes from 1 SMS to 2, 6 proofs from 4 to 9, 8 proofs from 6 to 12.

### Checksums: CRC-32 per payload, CRC-16 per frame

Neither is security (the spec says so too); they catch damaged and mixed-up
parts. **CRC-32/ISO-HDLC** (the zlib CRC) is the last 4 payload bytes;
**CRC-16/CCITT-FALSE** of each frame's text is its last 3 characters. CRCs
detect every single-bit error and every burst up to their width, are tiny to
implement, and need no dependency; the spec's truncated SHA-256 would need
`crypto` for no gain here. The per-frame CRC names the damaged part, so the
app can ask for just that part again; the payload CRC catches parts of two
messages with the same id. A test flips every bit of a payload and
substitutes characters across every position of every frame: nothing gets
through as a different token.

### Alphabet: base64url, case-sensitive

Frames use only `A-Z a-z 0-9 - _ .`: all in the GSM-7 basic table, one
septet each, so a frame never switches the SMS to UCS-2. The case-insensitive
alternative (base32) is 20% longer, so the payload is case-sensitive: only
the `SAKO1` magic is accepted in any case. A case-changed payload is
reported as damaged and is never decoded wrongly. SMS apps do not change
case; people retyping might.

### Frame size: 153 characters per part

In parts mode a frame is at most **153** characters (`maxFrameChars`,
40 to 160): one segment of a concatenated GSM-7 SMS. Each part is sent as its
own text, which could hold 160. The 7 spare characters are a margin for SMS
apps that append text. Whether that margin is needed is **unverified**, and
the week 7 field test should measure it. A part carries 132 to 134 payload
characters; 99 parts maximum.

## Wire format (version 1)

### Text frames

```
one-frame message      SAKO1.<payload>.<fcs>
part i of n (n >= 2)   SAKO1.<id>.<i>.<n>.<chunk>.<fcs>
```

| Field | Meaning |
|---|---|
| `SAKO1` | magic and frame version (any case accepted) |
| `id` | 4 random base64url characters (24 bits), ties parts together; not secret |
| `i`, `n` | part number and count, decimal, no leading zeros, 2 <= n <= 99 |
| `payload`, `chunk` | unpadded base64url of the binary payload, or a slice of it; chunks of parts 1..n concatenate to the payload |
| `fcs` | CRC-16/CCITT-FALSE of the frame text before the last `.` (magic as `SAKO1`), 3 base64url characters |

A one-frame message has no id or part numbers (it cannot be mixed up). That
saves 9 characters, which is what lets a 1-proof token fit one SMS (153
characters). The link form (spec "Mode L") is `<base>#<one-frame message>`.

**Reading pasted text.** The assembler finds every `SAKO1.` that is not glued
to a preceding base64url character. It joins the frame across whitespace,
line breaks (LF/CRLF), NBSP and zero-width characters, and skips `>` quote
markers at line starts. It stops at any other character (quotes, brackets,
punctuation), and ignores anything glued after the 3 checksum characters. So
"Sako part 2: “SAKO1…”, thanks" works, and so does a whole thread pasted at
once. A raw `cashuB`/`creqA` string wrapped over lines is rejoined; the right
end is the longest join that decodes as exactly one CBOR item.

### Binary payload

```
byte 0     version (high nibble) = 1 | type (low nibble)
             0 compact token   1 raw token   2 payment request   3 sealed (reserved)
...        type body
last 4     CRC-32/ISO-HDLC of all preceding bytes, big-endian
```

**Type 0, compact token**: used only for an exact round trip: unit `sat`,
every amount a power of two, every secret 64 lowercase hex characters, `C` 33
bytes, proof keys exactly `a s c [d]`, DLEQ layout uniform across proofs, no
witness, spend-info, `pe` or unknown fields.

```
u8        flags: bit0 every proof has DLEQ   bit1 memo
                 bit2 base64 had '=' padding bit3 proofs carry "d": null (CDK)
                 bit4 memo after "t"         bit5 "cashu:" prefix
                 bit6 mint URL began "https://" (not stored)   bit7 reserved 0
u8 + ...  mint URL (UTF-8, <= 255 bytes)
u8 + ...  memo (UTF-8, <= 255 bytes)                    if bit1
varint    keyset group count, then per group:
            u8 + ... keyset id bytes; varint proof count; per proof:
            u8 log2(amount) | 32 B secret | 33 B C | [32 B e | 32 B s | 32 B r]
```

**Type 1, raw token**: one form byte, then either the CBOR bytes of a
`cashuB` token (bit0, with bit1 padding and bit2 `cashu:` prefix) or the whole
token string as UTF-8 (form byte 0: `cashuA`, non-canonical base64,
anything else). Carrying the CBOR avoids base64-encoding text that is already
base64. This is what P2PK-locked (NUT-10) tokens use today.

**Type 2, payment request**: the `creqA…`/`creqb1…` string as UTF-8.
**Type 3, sealed**: reserved, rejected with `SakoUnsupportedPayload`.

### Differences from the week 1 spec (sections 4.3, 4.4, 9)

| Spec | 0.1 | Why |
|---|---|---|
| truncated SHA-256 checksum | CRC-32 (payload) + CRC-16 per frame | no dependency, guaranteed burst detection, names the bad part |
| unit byte | none; `sat` implied, others go raw | saves a byte; bit7 is kept free for a unit byte later |
| one keyset only | keyset groups | CDK can send proofs from several keysets |
| no layout flags | padding, `d: null`, memo position, `cashu:`, `https://` flags | exact round trip of CDK and cashu-ts style tokens |
| memo must be GSM-safe | memo is any UTF-8 (<= 255 bytes) | it travels inside base64, so it cannot affect the SMS alphabet |
| raw = UTF-8 string | raw = CBOR bytes when exact | 25% smaller for locked tokens |
| `SAKO1.<id>.<i>.<n>.<chunk>` | adds `.<fcs>`; one-frame form without id/i/n | per-part damage detection; 1 proof fits 1 SMS |
| `SakoMode.auto` | `single` (default) / `parts` | the app decides when to fall back to parts |
| deps `cbor`, `crypto`, `convert` | none | small CBOR subset implemented and tested here |
| `SmsTransport` model | not in 0.1 | belongs to the week 4 NUT-18 draft |

## Sizes

From `dart run tool/measure.dart`. **Test-mint-shaped** rows: synthetic proofs
encoded by CDK 0.18.7 against the real test mint URL and keyset id, whose
`cashuB` lengths equal the **real** test-mint tokens in Appendix A of the spec
(checked by a test). Sako columns are measured on those strings. One SMS =
160 characters; longer messages use parts of 153.

| Sats | Proofs | `cashuB` chars (no DLEQ / with DLEQ) | SMS | Sako chars | SMS | parts (153) | Sako + DLEQ chars | SMS |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 1 | 1 | 238 / 382 | 2 / 3 | **153** | **1** | 1 | 281 | 2 |
| 10 | 2 | 386 / 674 | 3 / 5 | **241** | **2** | 2 | 497 | 4 |
| 100 | 3 | 538 / 970 | 4 / 7 | **329** | **3** | 3 | 713 | 5 |
| 1000 | 6 | 994 / 1858 | 7 / 13 | **593** | **4** | 5 | 1361 | 9 |
| 5000 | 8 | 1298 / 2450 | 9 / 17 | **769** | **6** | 6 | 1793 | 12 |

Each further proof adds 66 bytes (88 characters) without DLEQ and 162 bytes
(216 characters) with it. Synthetic sweep (same mint URL): 4 proofs 417
characters, 3 SMS; 10 proofs 945, 7 SMS; 16 proofs 1473, 10 SMS. A
P2PK-locked token (raw today) is 377 characters for 1 proof and 2332 for 8
(3 and 16 SMS).

What a segment costs a user, and how many segments phones deliver reliably,
are not measured here.

## Tests

```bash
dart pub get && dart analyze && dart test
dart run tool/measure.dart        # size tables (prints sizes, never tokens)
```

- `test/vectors/cdk_synthetic_tokens.json`: 21 synthetic tokens encoded by CDK
  0.18.7, with the expected Sako frames (see `test/vectors/README.md`).
- `test/vectors/gsm7_reference.json`: hand-written GSM-7/UCS-2 segment table.
- Seeded property tests: 2000 random tokens round-tripped (both layouts,
  1-3 keysets, memos, DLEQ on/off, random part sizes 40-160) through shuffled
  frames; 400 runs with random drops, duplicates and paste blocks; every
  payload bit flipped; single-character substitutions across every frame
  position; 3000 random strings checked against an independent GSM-7
  counter.

No real or spendable token and no mnemonic is in this package. All vectors
are synthetic; see the vectors README for how they were made.

## Licence

MIT, same as Sabi Wallet. See `LICENSE`.
