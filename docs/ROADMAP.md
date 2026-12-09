# Sabi Wallet roadmap: 3-month grant plan (Jan–Mar 2027)

Status: **proposal for Auwal's review** · Written 9 Dec 2026, updated 9 Dec 2026 after Shorguard became public · Drafted by the Sabi Wallet product-lead bot
Replaces the earlier plan of "Sako 8-week pick (14 Dec 2026 to 7 Feb 2027), Shorguard next, OpenSats reapplication around Feb 2027 with a ~6-month ask".

Every number below is one of three things, and it is labelled:
- **(measured)**: read from GitHub or the repo on 9 Dec 2026;
- **(target)**: a goal for the 3 months, not an achievement;
- **(estimate)**: a judgement, not a measurement.

Sabi has **no verified user count**. Nothing here claims one.

---

## 1. Why the roadmap changed

OpenSats declined the application on 9 Dec 2026. Their evaluators said:

| # | Feedback | What it means for the roadmap |
|---|---|---|
| 1 | The work looked mostly like UI/UX, tests, localization and docs, which one AI coding subscription could finish in under a month. If Auwal is mainly a product designer, BTrust was suggested. | Centre the plan on protocol and library work that Sabi designs and maintains itself. Move UI, tests and docs to background maintenance. |
| 2 | The "bandwidth optimized" work depends on the breez-spark SDK, so the real work falls on Breez and Spark developers. | Pick a feature whose hard parts are ours, not an SDK's. Report honestly where we still depend on Breez or Cashu. |
| 3 | The wallet seems to have no users and looks like a portfolio showcase. | Add a user plan with measurable, privacy-respecting metrics and publish the numbers we actually get. |
| 4 | They thought nobody had worked on it for at least 7 months. | Out of date. Git history shows 60 commits on 6–8 Dec 2026 across branches, after a gap since late April 2026; releases v1.0.7 (6 Dec) and v1.0.8 (7 Dec) followed (measured from `git log --all` and GitHub releases on 9 Dec 2026). Keep a public, dated trail (tagged releases, monthly reports) so activity is easy to see. |

Their advice: apply for a shorter **3-month** grant with an ambitious roadmap, deliver strong reports and public proof of work, then apply for a longer follow-up. The next OpenSats window opens **1 Jan 2027**. Auwal's reply said the next application will be a 3-month grant built around a protocol-level piece of his own, with an aggressive roadmap, real user numbers and public reporting. BTrust waits until that feature of his own exists.

---

## 2. The protocol-level feature: options compared

Criteria: is the hard part ours (not Breez's)? Is it protocol or library work rather than UI? Does it serve Nigerians with poor connectivity? Can it show real users in 3 months? Can a solo maintainer finish it in 3 months?

| | **Sako: ecash by SMS (Cashu), on our own Cashu layer** | Shorguard: Bitcoin quantum-exposure engine | Own Lightning node stack (LDK) instead of Breez |
|---|---|---|---|
| What it is | A documented, tested SMS encoding and transport for Cashu tokens and NUT-18 payment requests, a pure-Dart package `sako`, and a proposed NUT-18 `sms` transport, with Sabi as the reference app. | Offline Rust crate (Dart and WASM bindings) that reports which Bitcoin outputs have exposed a public key, following draft BIP-362. | Run Sabi's own Lightning instead of Breez SDK Spark. |
| Ours, not Breez's? | Yes for the encoding, framing, offline checks and transport spec. The ecash itself is Cashu, and funding the mint uses Breez Spark. | Yes, fully independent of Breez. | Yes, but it replaces the whole wallet engine. |
| Protocol-level? | Yes, if the NUT-18 transport is proposed upstream and the package is reusable. | Yes, but it follows someone else's draft BIP, which may change. | Yes, but it is integration of an existing stack, not new protocol work. |
| Fits Nigeria / low connectivity? | Strong: SMS works without mobile data. | Weak: a security-analysis tool, not something users pay with. | Indirect. |
| Real users in 3 months? | Possible: BitDevs Kaduna volunteers, beta testers, other Cashu wallets. | Few: developers and researchers. | Few in 3 months. |
| Solo, 3 months? | Feasible: spec merged (#73), Rust Cashu crate drafted (#77), beta UI exists behind `SABI_ECASH_BETA`. | Phase 0 done; phases 0–3 were estimated at 11–15 weeks. Auwal is building it now in his own Claude Code. | Heavy; not scoped. |
| Main risk | SMS is not private and bearer tokens can be intercepted; ecash is custodial to its mint; upstream may not want an `sms` transport; feature phones (no app) are out of scope for v1. | Not aimed at wallet users, so it does little for "no users". | Months of node operation, liquidity and reliability work. |

### Recommendation: **Sako, built on our own Cashu layer**

Sako is the best fit for a 3-month grant:

1. **The hard parts are ours.** The compact SMS encoding, segmentation and reassembly, checksum, offline DLEQ check, "pending until online" claim, sealing or locking, the reusable Dart package and the proposed NUT-18 `sms` transport are all Sabi's design and code. Breez is used only to fund or melt ecash, the same as today.
2. **It answers "no users" directly.** It targets people who have a phone but unreliable data, a real Nigerian situation. A field test with volunteers gives real, countable usage.
3. **It gives public proof of work that evaluators can check.** A tagged package release, an upstream NUT pull request, test vectors, tagged beta APKs and a field-test report.

Honest limits to keep in every public description (from `docs/SAKO_SPEC.md`):
- Sako is **not** a feature-phone solution in v1. It needs an app on a smartphone to encode and read tokens. A gateway for basic or USSD phones would be custodial and is a separate study.
- Ecash is **custodial to its mint**. Sabi's non-custodial claim applies to the Lightning wallet only.
- SMS is **not private**. Anyone who reads a plaintext token first can spend it. Small caps, fast auto-claim and sealing or locking reduce this, but do not remove it.
- Never say "first". The narrow, honest claim is "a standard way to send ecash by SMS".

**Shorguard** stays the long-term flagship, as Auwal decided. Its repo became **public** on 9 Dec 2026, so it now joins the 3-month plan as an **open companion track** next to Sako. Sako stays the centrepiece because it is the one aimed at wallet users. Shorguard adds a second piece of original, Breez-independent open-source work (section 2.1).

**Marketplace (NIP-99, #71)** is product work, not protocol work. It continues as a secondary track (Auwal asked for it today) but is not a grant milestone.

### 2.1 Shorguard: open companion track

**What it is.** [Shorguard](https://github.com/auwalrg8/shorguard) is an open-source (MIT), offline-first Rust toolkit that checks whether the public key protecting a Bitcoin output has already been published on the blockchain. It follows the four exposure levels of the draft BIP-362 ("Output Public Key Exposure Classification", v0.8.0), which is not published or ratified yet. It does not make coins "quantum-safe" and does not score risk; its README says this plainly.

**Current state (from the repo, checked 9 Dec 2026):**
- Repo is **public**, MIT licence, 0 stars and 0 forks (measured). No releases or tags yet; nothing on crates.io or pub.dev.
- Phase 0 (spec, README, Rust workspace skeleton, test vectors) was committed 8 Dec 2026.
- Phase 1 (offline classifier) was merged on 9 Dec 2026 in [PR #1](https://github.com/auwalrg8/shorguard/pull/1): output-type recognition, structural and derived conditions, partial-history rules, evidence extraction from raw transactions, address and descriptor input, and a JSON report (`schema/report-0.1.0.json`). The commit message says all BIP-362 draft vector groups and the mainnet cases pass `cargo test`. We did not rerun the tests for this roadmap.
- The command-line tool, WebAssembly and Dart crates exist but are **stubs** ("not implemented yet").
- No CI workflow is set up in the repo (checked: no `.github` folder).
- Limits stated in its README: the rules come from a draft and may change; "not exposed" from confirmed chain data does not prove a key was never revealed; when it cannot tell, it reports `UNDETERMINED`.

**How it fits into the 3 months (small, concrete milestones):**

| Month | Shorguard deliverable | Public proof of work |
|---|---|---|
| December 2026 | Add CI (build and `cargo test` on every push). | Public repo, green CI badge, PR #1. |
| January 2027 | Command-line tool: read a transaction, address or descriptor and print the JSON report. Tagged `v0.1.0` release with binaries. | Tagged release, README usage example. |
| February 2027 | WebAssembly build with a small static demo page, so anyone can paste a transaction and see the report. | Demo link, tagged release. |
| March 2027 | Dart bindings and, if time allows, an opt-in "exposure" view in Sabi for the user's own addresses (read-only, no keys leave the device). Re-check the BIP-362 draft for changes. | Tagged release, short write-up in the March report. |

These are kept small on purpose so they do not take time from Sako. Each month's public report covers both tracks.

**How it strengthens the "ours, not Breez's" case.** Shorguard has no dependency on Breez or Spark: it is a standalone Rust engine with its own spec, test vectors and report format, and it runs offline. Together with Sako, Sabi can show two original open-source projects that it designs and maintains itself, one aimed at everyday payments in Nigeria (Sako) and one aimed at Bitcoin's longer-term security questions (Shorguard). Honest caveat: Shorguard follows someone else's draft BIP, so the claim is "our implementation and tooling for the draft BIP-362", not "our BIP".

---

## 3. Where things stand today (9 Dec 2026)

| Item | State |
|---|---|
| Sako spec | Merged to main ([PR #73](https://github.com/auwalrg8/Sabi/pull/73), `docs/SAKO_SPEC.md`). Decisions D1–D8 are still open until Auwal approves. |
| Cashu layer | Rust crate `rust/sabi_cashu` over cdk 0.18.7, test mint only ([draft PR #77](https://github.com/auwalrg8/Sabi/pull/77)). cdk-dart is the other route in the spec (A6). Route not decided. |
| Ecash UI | Beta screen behind `SABI_ECASH_BETA` (off by default), using a fake wallet. |
| Nostr signing fix | [PR #79](https://github.com/auwalrg8/Sabi/pull/79) open, Auwal reviews. |
| Tests and CI | [PR #81](https://github.com/auwalrg8/Sabi/pull/81) open, Auwal reviews. |
| Shorguard | Public repo [auwalrg8/shorguard](https://github.com/auwalrg8/shorguard) (MIT). Phase 1 offline classifier merged ([PR #1](https://github.com/auwalrg8/shorguard/pull/1), 9 Dec 2026). No Shorguard code is in auwalrg8/Sabi. See section 2.1. |
| Releases | Latest v1.0.8 (7 Dec 2026) (measured). |
| GitHub APK downloads | v1.0.8: 5, v1.0.7: 3 (measured 9 Dec 2026). These are **download counts, not users**: they include the team, bots and repeat downloads. |
| Repo | 6 stars, 1 fork (measured 9 Dec 2026). Not a user metric. |

---

## 4. Three-month milestones (January to March 2027)

The grant window opens 1 Jan 2027. December is pre-grant groundwork: it builds public evidence before applying. Dates are proposed, not commitments.

### December 2026 (before the application): groundwork and evidence
- Decide the Cashu route (Rust crate #77 + flutter_rust_bridge, or cdk-dart) and the per-user ecash cap.
- Real Cashu behind `SABI_ECASH_BETA` against the **test mint only**; record APK size and 16 KB alignment.
- Measure real token sizes and fill in Appendix A of the Sako spec.
- Draft the 3-month OpenSats application from this roadmap (Auwal approves and submits).
- **Public proof:** tagged release with changelog; a public "roadmap" page (this file).

### Month 1, January 2027: the Sako protocol core
- `sako` 0.1 package: compact binary codec, GSM-7 checks, framing, segmentation, reassembly, checksum, raw `cashuB` fallback.
- Public test vectors and property tests; round-trip must give a byte-for-byte-valid token or fall back to raw.
- Spec v0.2 published openly (encoding, frames, error cases, security caveats).
- Draft NUT-18 `sms` transport text. **Ask the Cashu developers:** started with Auwal's [GitHub discussion "Proposal: SMS transport for Cashu tokens (Sako)" on cashubtc (#1303)](https://github.com/orgs/cashubtc/discussions/1303); follow the replies and adjust the draft before a NUT pull request.
- Shorguard: command-line tool and tagged `v0.1.0` release (section 2.1).
- **Public proof:** `sako` v0.1.0 tagged release (and pub.dev if Auwal agrees), spec v0.2, **January progress report**.

### Month 2, February 2027: Sako in Sabi, offline-safe
- Send by SMS (pre-filled `sms:` intent, no SMS permission) and receive (App Link, share to Sabi, paste).
- "Pending until online" and auto-claim; offline DLEQ check with cached mint keys.
- Sealing or locking prototype (NUT-18 payment request carrying the receiver's key).
- Mint and melt ecash via the Breez Spark wallet, still capped and test-mint-first.
- Shorguard: WebAssembly build and small demo page (section 2.1).
- **Public proof:** tagged **Sabi beta APK** with Sako, a demo video, **February progress report**.

### Month 3, March 2027: field test, users, upstream
- Field test with volunteers (BitDevs Kaduna and beta testers) on low-data phones: delivery success, segment limits, MMS conversion, App Link behaviour. Publish only measured results, including failures.
- Open the NUT pull request on `cashubtc/nuts` (Auwal approves and posts); track review.
- Outside use: ask other Cashu wallets or developers to try the `sako` package; count only those who confirm publicly or by opt-in.
- Real-mint beta only if the cap, mint choice and Nigeria legal check are settled by Auwal.
- Shorguard: Dart bindings and optional opt-in exposure view in Sabi (section 2.1).
- **Public proof:** field-test report, NUT PR link, **March progress report** and a **final 3-month report**; evidence pack for the longer follow-up grant.

### Public reporting cadence
- One public progress report per month (repo `docs/reports/YYYY-MM.md`, linked from the README; short version as an @SabiWallet draft for Auwal to approve).
- Every report: what shipped (with links to tags, PRs), what did not, measured numbers only, next month's plan.
- Tagged releases for every package and APK milestone, with checksums (CI already attaches APK checksums).
- The monthly reports cover both tracks: Sako (centrepiece) and Shorguard (companion).

---

## 5. Getting real users (targets, not claims)

**Starting point:** no verified user count. The only public numbers are GitHub APK download counts (above), which are not users.

### Who to reach first
1. **BitDevs Kaduna and local Bitcoin meetups**: field-test volunteers and first testers.
2. **Beta testers who opt in** through a simple form or a Nostr/X post (draft, Auwal approves).
3. **Other Cashu wallets and developers** who could use the `sako` package or the `sms` transport. Each outside adopter is strong proof for a grant.
4. **People with unreliable data**, reached through community groups Auwal is part of. Keep small amounts and test mints until the real-mint decisions are made.

### How to measure honestly, without breaking privacy
Sabi is non-custodial and should not track users. Use only counts that need no personal data:

| Metric | Source | Privacy note |
|---|---|---|
| APK download counts per release | GitHub release asset download counts (public API) | No personal data. Say "downloads", not "users". |
| Opt-in beta tester sign-ups | A form where people choose to sign up | Only people who volunteer. Store the minimum. |
| Field-test participants and results | Test session log kept by Auwal | Count participants; no phone numbers published. |
| Ecash / Sako activity | Only if a mint we control publishes aggregate stats, or testers opt in to report | Never log tokens, phone numbers or keys. Third-party mint stats are not ours to claim as users. |
| Outside adopters of `sako` | Public GitHub dependents, pub.dev listing, or confirmation from the project | Count only confirmed adopters. |
| Contributors | GitHub contributors list | Public. |

Do **not** add hidden analytics or device identifiers to the wallet.

### Targets for end of March 2027 (targets, proposed for Auwal to adjust)
- **(target)** 30 field-test or beta participants who have sent or received a Sako message at least once, counted by session log and opt-in.
- **(target)** 1 outside project or wallet that has tried the `sako` package or reviewed the `sms` transport.
- **(target)** 3 public monthly reports and at least 3 tagged releases (package, beta APK, fixes).
- **(target)** 1 upstream NUT pull request opened.

These are goals to plan against. Reports will publish whatever the real numbers are.

---

## 6. What to drop or deprioritize

| Item | Change | Why |
|---|---|---|
| UI redesigns and polish | Deprioritize; only fix bugs that block Sako or releases | OpenSats saw the proposal as UI-heavy. |
| Docs-only work (beyond the Sako spec, security and architecture docs already merged) | Deprioritize | Same. Docs support the work; they are not the work. |
| Localization beyond the strings Sako screens need | Deprioritize native-speaker review to later, unless a reviewer is easy to find | UI/localization-heavy impression. |
| Broad test and cleanup sweeps (#70) | Keep only what protects releases and security (secret scanning, release CI) | Maintenance, not grant-worthy. |
| "Bandwidth optimized" work that depends on breez-spark | Drop from the grant story | The evaluators said the real work falls on Breez and Spark. |
| Marketplace (#71) | Secondary track, not a grant milestone | Product work on an existing Nostr spec. |
| Play Store relisting, Branta, language and voice kit, Arkade Dart SDK, LDK | Later / parked | Not protocol work we own, or waiting on others. |
| Shorguard | Keep as an **open companion track** with small monthly milestones (section 2.1); not the centrepiece | Now public; adds original, Breez-independent work, but is not aimed at wallet users. |

---

## 7. Open decisions for Auwal
1. Confirm Sako as the centre of the 3-month OpenSats application.
2. Cashu route: Rust crate (#77) + flutter_rust_bridge, or cdk-dart.
3. Per-user ecash cap and which real mint (if any) for a later beta.
4. How much of the application to give Shorguard as the companion track (the repo is now public).
5. The user targets in section 5.
6. SMS-transport outreach to the Cashu developers: posted by Auwal as [cashubtc discussion #1303](https://github.com/orgs/cashubtc/discussions/1303).
