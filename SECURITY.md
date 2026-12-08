# Security policy

Sabi Wallet holds the keys to real money. If you find a security problem,
please report it privately so it can be fixed before anyone else can use it.

## Reporting a vulnerability

**Preferred channel: GitHub private vulnerability reporting.**
Open a private report here:
[github.com/auwalrg8/Sabi/security/advisories/new](https://github.com/auwalrg8/Sabi/security/advisories/new)

> **Note for the maintainer:** private vulnerability reporting was turned off
> for this repository when this file was written (checked on 8 Dec 2026). Until
> it is turned on, outside reporters cannot use the link above. Enable it under
> **Settings > Code security > Private vulnerability reporting**.

Please **do not**:

- open a public GitHub issue or pull request that describes the problem;
- post details on X ([@SabiWallet](https://x.com/SabiWallet)), Telegram
  ([t.me/sabiwallet](https://t.me/sabiwallet)) or any other public channel.
  Those are public community channels. You can use them to ask how to reach
  the maintainer privately, but not to share vulnerability details.

There is no dedicated security email address at the moment.

### What to include

- The app version (Settings, or the release tag) and the device / Android
  version you used.
- Clear steps to reproduce the problem.
- What an attacker could do with it (the impact), and what they would need
  first (for example, physical access to an unlocked phone).
- Any proof-of-concept code, logs or screenshots. Never include a real
  recovery phrase, private key or API key.

We cannot promise a fixed response time. Reports are handled by a small team
and are looked at as soon as possible.

## Supported versions

| Version | Supported |
|---|---|
| The [latest release on GitHub Releases](https://github.com/auwalrg8/Sabi/releases/latest) | Yes |
| Older releases | No |

Security fixes go into the next release. Please update to the latest release
before reporting, and check that the problem still exists there.

## Scope

In scope:

- The Flutter app in this repository (`lib/`, plus the Android and iOS
  project files).
- The push-notification API in `vercel-api/`.
- The Firebase Cloud Functions and Firestore rules in `firebase/`.

Out of scope (please report these to their owners):

- Third-party services and libraries the app depends on: the Breez SDK and
  the Spark operators / Spark Service Provider, Nostr relays, nostr.build,
  VTU.ng, Firebase / Firebase Cloud Messaging, and the public currency API.
  If a bug in one of these affects Sabi users in a way specific to how Sabi
  uses it, you can still report that part to us.
- The separate backend repository linked from the issue template
  (`.github/ISSUE_TEMPLATE/config.yml`):
  [sabiwallet/sabi-wallet-backend](https://github.com/sabiwallet/sabi-wallet-backend).
  It was not reachable when checked on 8 Dec 2026 (private or moved), so it is
  not covered by this policy.

For how the app handles keys and which parts depend on other parties, see
[docs/non-custodial.md](docs/non-custodial.md) and
[docs/architecture.md](docs/architecture.md).

## Protecting your wallet

- Write your 12-word recovery phrase on paper and keep it offline. Do not
  store it in screenshots, notes apps, cloud drives or chats.
- Never share your recovery phrase or your Nostr private key (`nsec`) with
  anyone. Only type your recovery phrase into the app's own restore screen.
- Download the Android APK only from
  [GitHub Releases](https://github.com/auwalrg8/Sabi/releases/latest).
- Set an app PIN. Note that the PIN locks the app screens; it is not a
  replacement for keeping your recovery phrase safe.
