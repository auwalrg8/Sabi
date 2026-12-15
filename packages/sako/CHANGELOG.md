# Changelog

## Unreleased

- Five-state DLEQ result (`SakoDleqState`, `classifySakoDleq`): valid,
  invalid, noDleqInToken, mintKeysNotCached, unknownMint.
- NUT-07 helpers (`SakoNut07`, `SakoSpendState`, `SakoSpendSummary`).
- SMS gateway interface (`SakoSmsGateway`), the intent default
  (`SakoIntentGateway`) and an operator-server skeleton
  (`SakoHttpSmsGateway`, mock tests only; provider details unverified).

- `findSakoFrames` and `SakoFrameScan`, and `SakoFrame` is now exported:
  find every verified frame in a piece of text without choosing a transfer,
  so an app can track several partial transfers at once (Sabi week 3).

## 0.1.0 (unreleased, not published)

First version of the pure-Dart core (Sako week 2).

- Compact, lossless codec for Cashu V4 (`cashuB`) tokens (payload type 0),
  with an exact-string self-check and a raw fallback (type 1) that carries
  the token's CBOR bytes or its UTF-8 string.
- DLEQ proofs stripped by default (`SakoOptions.includeDleq`),
  `CashuTokens.stripDleq` / `hasDleq`.
- Payment requests (`creqA…`, `creqb1…`) carried verbatim (type 2); type 3
  (sealed) reserved.
- GSM-7 helpers: `Gsm7.isSafe`, `isBasic`, `septetCount`, `segments`,
  `analyze`, `ensureSafe`.
- Text frames `SAKO1.<payload>.<fcs>` and `SAKO1.<id>.<i>.<n>.<chunk>.<fcs>`
  with CRC-16 per frame and CRC-32 per payload; parts of at most 153
  characters by default.
- `SakoAssembler` and `SakoPayload.parse`: out-of-order, duplicate,
  damaged, missing and mixed-transfer frames; paste-tolerant.
- Typed errors (`SakoChecksumError`, `SakoIncomplete`, `SakoWrongTransfer`,
  `SakoConflictingFrame`, `SakoUnsupportedVersion`, `SakoUnsupportedPayload`,
  `SakoFormatError`, `SakoNotGsmSafe`, `SakoTooLarge`).
- Synthetic test vectors encoded by CDK 0.18.7, GSM-7 reference table, seeded
  property tests, `tool/measure.dart`.
