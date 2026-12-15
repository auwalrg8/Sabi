# Sako test matrix (template)

Status: **template. Nothing below has been tested.** Written 15 Dec 2026 for
Sako week 3, on a Linux build box with no phone, no SIM and no Mac. Every cell
says `NOT TESTED`. Replace a cell only with what you saw on a real device, and
fill in the device log at the bottom. Do not copy results from elsewhere.

Related: `docs/SAKO_SPEC.md` (sections 4, 5, 8), `docs/SAKO_APPLINKS_PENDING.md`,
`packages/sako/README.md` (sizes).

## Rules for testers

- **Test mint only:** `https://testnut.cashudevkit.org`. Testnut sats are not
  real. Never use a real mint or real money for these tests.
- **Small amounts,** and claim every token you send (or let it be claimed)
  before you finish. Anyone who sees a Sako text can spend it.
- **Never paste a token, a frame, a screenshot of one, or a recovery phrase**
  into an issue, a chat, a spreadsheet or this file. Record lengths, counts
  and yes/no only.
- Note the SMS app's **version** and the phone's **Android/iOS version** for
  every result.

## The build to install

Build on the dev machine with the Sako flag **on** (it is off by default and the
default APK has no Sako UI):

```bash
flutter build apk --debug --dart-define=SABI_SAKO_BETA=true
adb install -r build/app/outputs/flutter-apk/app-debug.apk
```

Debug APK path: `build/app/outputs/flutter-apk/app-debug.apk` (arm64 only, see
`android/app/build.gradle.kts`). The week 3 box also kept a copy of the flag-on
build at `build/app/outputs/flutter-apk/app-debug-sako.apk`; rebuild rather
than trust an old copy. In the app: Profile → Ecash → **Sako SMS (debug)**
(the button only exists in flag-on builds). Make the test mint active in the
mint picker first.

iOS: no build was made here (no Mac). Build from Xcode with
`--dart-define=SABI_SAKO_BETA=true` in the Flutter build settings.

## What to check

| ID | Check | How | Record |
|---|---|---|---|
| C1 | **Prefill works** | Debug screen → Create token → Send message / Send part 1 of N. | Does the SMS app open with the number and the text filled in? Any text missing at the start or end? |
| C2 | **Prefill length limit** | Single mode with 1, 3 and 8 proofs (the debug screen shows the character count; about 153, 329 and 769 characters by `packages/sako` sizes). | Longest body that arrives complete in the compose box. Is it cut silently? |
| C3 | **Newline handling** | Copy all / Share all (parts joined by line breaks), paste into the SMS app and send. | Are line breaks kept, turned into spaces, or removed? Does the receiver still get every part (debug screen progress)? |
| C4 | **Link detection** | Receive a text containing `sako://claim#SAKO1…` (the https link cannot be tested until the domain exists). | Is it shown as a tappable link? Does tapping open Sabi? |
| C5 | **Segment splitting** | Send single-mode texts of 2, 4 and 6 segments. | Does the receiver get one joined message or several pieces? In what order? Does pasting the pieces into Sabi complete the transfer? |
| C6 | **MMS conversion** | Same long texts as C5. | Does the app convert a long text to MMS (needs mobile data, costs more, may fail)? At how many segments? Is there a setting? |
| C7 | **Long-press copy** | On the receiving phone, long-press the message → Copy, then Sabi → From clipboard. | Is the copied text exactly the message (no added "Sent from…", no date)? Does Sabi complete or report a damaged part? |
| C8 | **Share to Sabi** (Android) | Long-press or select the message → Share → Sabi. | Is Sabi in the share sheet? Does Sabi come to the front (not a second copy inside the SMS app's task)? Does progress update? |
| C9 | **Parts mode** | Separate parts (153 characters each), send each with the step flow. | Does each part arrive as one SMS? Does the SMS app add a signature or footer (the 7-character margin, see the package README)? |
| C10 | **Charset** | Look at the segment count the SMS app shows, if it shows one. | Does a Sako text stay GSM-7 (160/153 per segment) or switch to Unicode (70/67)? |

## Matrix

Columns are the checks above. Fill one row per app and phone; add rows for
other phones.

| SMS app (version) · phone (OS) | C1 | C2 | C3 | C4 | C5 | C6 | C7 | C8 | C9 | C10 |
|---|---|---|---|---|---|---|---|---|---|---|
| Google Messages · Android | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED |
| Samsung Messages · Samsung Android | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED |
| Truecaller (as default SMS app) · Android | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED |
| Textra · Android | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED |
| OEM default: Tecno (HiOS) Messages | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED |
| OEM default: Infinix (XOS) Messages | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED |
| OEM default: itel Messages | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED |
| OEM default: Xiaomi / Redmi Messages | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED |
| OEM default: other (name it) | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED |
| iOS Messages (SMS, not iMessage) · iPhone | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | n/a (no share extension yet) | NOT TESTED | NOT TESTED |
| WhatsApp share (non-SMS fallback) · Android | n/a (not SMS) | NOT TESTED | NOT TESTED | NOT TESTED | n/a | n/a | NOT TESTED | NOT TESTED | NOT TESTED | n/a |
| WhatsApp share (non-SMS fallback) · iPhone | n/a (not SMS) | NOT TESTED | NOT TESTED | NOT TESTED | n/a | n/a | NOT TESTED | n/a (no share extension yet) | NOT TESTED | n/a |

The OEM rows are the apps the owner expects testers in Nigeria to have; which
phones are actually available is for the owner to confirm. This file makes no
claim about market share. For iOS, turn iMessage off (or use a non-Apple
recipient) so the test really goes over SMS.

## Cross-cutting checks (per phone)

| Check | Result |
|---|---|
| No SMS permission prompt at any point (install, first run, send, receive) | NOT TESTED |
| Flag-off build (plain `flutter build apk --debug`): Sabi is **not** in the share sheet, `sako:` links do not open it, no Sako button | NOT TESTED |
| Flag-on build after a flag-off build on the same phone, and back: share entry appears and disappears | NOT TESTED |
| Cold start from a share or link (Sabi not running) | NOT TESTED |
| Share while Sabi is open on another screen, and while the PIN screen is showing | NOT TESTED |
| Partial transfer survives killing the app (debug screen still shows "Have k of n") | NOT TESTED |
| Partial transfer expires after 3 days | NOT TESTED |
| Same texts received twice: second claim says "already claimed" | NOT TESTED |
| Offline receive: claim fails with a clear message, retry works when back online | NOT TESTED |
| Clipboard: Android 13+ hides the copied token in the clipboard preview; it is cleared after 60 s | NOT TESTED |
| App Link `https://<domain>/s#…` opens Sabi (blocked: no domain until January 2027) | NOT TESTED |

## Device log

| Date | Tester | Phone, OS version | SIM / network | SMS app, version | Build (commit, flag) | Notes |
|---|---|---|---|---|---|---|
| | | | | | | |
