# Nigerian language packs: Phase 1 (string audit and pack skeleton)

Status: draft, 15 Dec 2026. Base: `origin/main` at `9b03812a`.

Goal of the project: reviewed ARB files for Hausa, Yoruba, Igbo and Nigerian Pidgin, shipped in Sabi first and later published so other Flutter wallets can reuse them. Phase 1 only audits and prepares. It adds no translations and does not change what users see.

## Summary

| Item | Result on `origin/main` |
| --- | --- |
| English keys in `app_en.arb` | 174 unique message keys |
| Hausa keys in `app_ha.arb` | 174, none missing against English |
| Yoruba keys in `app_yo.arb` | 174, none missing against English |
| Hausa or Yoruba review | No review recorded. Treated as unreviewed. |
| Igbo and Pidgin | Skeleton files added (see below) |
| Hard-coded English UI strings outside ARB | about 1,490 occurrences in 131 files (see audit) |

The earlier plan note said about 175 English keys and 163 each for Hausa and Yoruba. That matched an older `main`: before commit `7299aed4`, Hausa and Yoruba had 156 keys against 165 English. Later commits filled the gaps, so today all three files have the same 174 keys.

`enterAmount` is defined twice in all three ARB files, with the same value in English and Hausa but two different Yoruba values ("Tẹ Iye" and "Tẹ Iye sii"). JSON keeps the last one. This is harmless but should be cleaned up in Phase 2.

## Files in this folder

- `audit.md`: the audit method, key counts and hard-coded string counts.
- `hardcoded-strings.csv`: every hard-coded English UI string found, with file, line, area and kind.
- `term-list.csv`: English Bitcoin, Lightning, Cashu, Nostr, Trade, bills and Naira terms used in the app, with empty columns for the four languages and a review status.
- `exonumia-note-draft.md`: a draft note to the Exonumia glossary project. Not sent.

## Skeleton files

- `lib/l10n/app_ig.arb` (Igbo) and `lib/l10n/app_pcm.arb` (Nigerian Pidgin).
- Each has all 174 English keys. Every value is the English source text, and the file starts with an `@@x-status` note saying it is a skeleton. Nothing in them is a translation.
- Why English text and not empty values: `flutter gen-l10n` accepts empty values, but it then generates empty strings, so a screen would show blanks instead of falling back to English. English text is safe if a skeleton is ever loaded by mistake.
- `pcm` works with `flutter gen-l10n` without changes. Flutter's own Material, Widgets and Cupertino localizations do not include `pcm` or `ig`, but Sabi already uses fallback delegates in `lib/l10n/localization.dart` that load English for any locale Flutter does not ship. No custom delegate is needed.
- Not wired in: `Localization.all` in `lib/l10n/localization.dart` still lists only English, Hausa and Yoruba, so the language picker and saved settings are unchanged. `test/l10n/localization_test.dart` checks this, and checks that the skeletons keep the English text until real translations land.
- History: Sabi had a Pidgin ARB before (130 keys). Commit `262319ed` on 6 Dec 2026 removed the Pidgin locale. Those old strings were not restored here, and they would need native review anyway.

## Exonumia glossary

The published glossary (`exonumia-cc/glossary.exonumia.africa`, MIT) says it has "359 terms across 14 categories in 4 languages: English, Gĩkũyũ, Kiswahili and Soomaali". Hausa, Yoruba, Igbo and Pidgin are not published yet. So the packs cannot be described as "built from the glossary" today. Credit the glossary only for terms actually taken from it, if and when those languages are published. Do not copy content from Exonumia's main site content, which is CC BY-NC-SA 4.0.

## Not done in Phase 1

- Moving hard-coded strings into ARB. There are about 1,490 of them, many with interpolated values, so this is Phase 2 work and not small.
- Any translation. Native-speaker review is needed for Hausa and Yoruba, and native-speaker drafts plus review for Igbo and Pidgin.
- Publishing anything.
