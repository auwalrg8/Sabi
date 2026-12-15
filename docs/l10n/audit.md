# String audit (Phase 1)

Base: `origin/main` at `9b03812a`, 15 Dec 2026.

## 1. ARB keys

| File | Unique message keys | Missing against English | Extra keys |
| --- | --- | --- | --- |
| `lib/l10n/app_en.arb` | 174 | n/a | n/a |
| `lib/l10n/app_ha.arb` | 174 | 0 | 0 |
| `lib/l10n/app_yo.arb` | 174 | 0 | 0 |
| `lib/l10n/app_ig.arb` (new skeleton) | 174 | 0 | 0 |
| `lib/l10n/app_pcm.arb` (new skeleton) | 174 | 0 | 0 |

`flutter gen-l10n` writes `{}` to `untranslated_messages.json`, meaning it finds no missing keys.

10 Hausa and 10 Yoruba values are identical to English, mostly names kept as is (Sabi Wallet, sats, Lightning, Bitcoin, Zaps, Biometric, Scan QR). Identical text does not mean reviewed.

Only 9 files under `lib/` call `AppLocalizations.of`, and there are 44 `l10n.` lookups. Most of the app's text is still written directly in Dart.

## 2. Hard-coded English strings

Method: a script scanned every Dart file under `lib/` except `lib/l10n`, generated bridge code and config files. It collected string literals used as UI text: `Text(...)`, labels, titles, hints, tooltips, subtitles, messages, button labels, badges, error and status variables, `SabiDetail(...)` rows, label lists such as `labels:` and `stepLabels:`, switch arms that return display text, and user-facing messages built in services (payment errors, notifications, receipts, PIN lockouts). It skipped logs, `toString()` output, URLs, storage keys, routes and debug logs. Results were spot-checked by hand, and fragments caused by nested quotes inside interpolations were fixed or removed. Adjacent string literals were joined.

This is a close count, not an exact one. A few strings may be missed or misclassified. Treat it as "about 1,490".

| Kind | Occurrences |
| --- | --- |
| Screen text | 1,411 |
| Notifications (system notifications, background sync, chat alerts) | 61 |
| Debug screen (`payment_debug_screen.dart`) | 12 |
| Receipt (PDF and share text) | 7 |
| SDK label passed to Breez | 2 |
| **Total** | **1,493** |
| Unique texts | about 1,220 |

By area:

| Area | Occurrences | Files |
| --- | --- | --- |
| wallet | 267 | 20 |
| trade | 254 | 26 |
| vtu (airtime, data, bills) | 242 | 19 |
| cashu (ecash) | 240 | 12 |
| profile | 149 | 8 |
| services (notifications, receipts, errors) | 76 | 15 |
| onboarding | 69 | 6 |
| shorguard (quantum exposure) | 57 | 4 |
| nostr | 53 | 4 |
| core (shared widgets, PIN) | 30 | 14 |
| send (Branta payee verification) | 29 | 1 |
| settings | 14 | 1 |
| auth | 13 | 1 |

165 occurrences (67 unique texts) repeat an English ARB value word for word, for example "Cancel", "Back" or "Language". Those can reuse the existing key in Phase 2.

The full list is in `hardcoded-strings.csv`. Columns: `area`, `file`, `line`, `kind`, `text`, `has_placeholder`, `arb_key_with_same_english`.

## 3. What this means for later phases

- Phase 2 should move hard-coded strings into ARB by area, starting with onboarding, wallet and profile, which new users see first.
- Strings with placeholders (`$amount`, interpolation) need ARB placeholders and metadata.
- Provider and company names (MTN, Glo, IKEDC, Minibits) and tickers (BTC, USDB, NGN) usually stay as they are.
- Only 174 keys exist today. After Phase 2 the packs will be several times larger, so reviewer effort should be planned on the full count.
