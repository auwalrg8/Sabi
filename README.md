<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="brand/logo/svg/sabi-wordmark-dark.svg">
    <img src="brand/logo/svg/sabi-wordmark-light.svg" alt="Sabi" height="96">
  </picture>
</p>

<h1 align="center">Sabi Wallet</h1>

<p align="center">
  <strong>A self-custodial Bitcoin and Lightning wallet built in Kaduna, Nigeria, for everyday money in naira.</strong>
</p>

<p align="center">
  <a href="#screenshots">Screenshots</a> •
  <a href="#features">Features</a> •
  <a href="#download">Download</a> •
  <a href="#getting-started">Getting started</a> •
  <a href="#project-structure">Project structure</a> •
  <a href="#contributing">Contributing</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Platform-Android-blue" alt="Platform"/>
  <img src="https://img.shields.io/badge/License-MIT-green" alt="License"/>
  <img src="https://img.shields.io/badge/Flutter-3.38-blue" alt="Flutter"/>
  <img src="https://img.shields.io/badge/Bitcoin-Lightning-orange" alt="Bitcoin Lightning"/>
</p>

---

## What is Sabi Wallet?

Sabi Wallet lets you hold, send and spend Bitcoin with balances shown in naira. Payments go over the Lightning Network, so they settle in seconds for a tiny fee. You can also pay for airtime, data, electricity and cable TV straight from your balance.

The wallet lives on your phone. Your recovery phrase is the only key to your money: Sabi never holds your funds and can't freeze or block them.

**Open source under the MIT License.**

---

## Screenshots

<p align="center">
  <img src="docs/screenshots/welcome.png" alt="Welcome screen" width="200">
  <img src="docs/screenshots/home.png" alt="Home: balance, quick actions and recent transactions" width="200">
  <img src="docs/screenshots/send.png" alt="Send: paste or scan a Lightning address, invoice or Bitcoin address" width="200">
</p>
<p align="center">
  <img src="docs/screenshots/bills.png" alt="Utilities: airtime, data, electricity and cable TV" width="200">
  <img src="docs/screenshots/profile.png" alt="Profile: Lightning address, Nostr and wallet settings" width="200">
  <img src="docs/screenshots/settings.png" alt="Settings: PIN, biometrics, language and notifications" width="200">
</p>

<p align="center"><sub>Welcome · Home · Send · Utilities · Profile · Settings. Balances and transactions are demo data.</sub></p>

---

## Features

| Feature | What it does |
|---------|--------------|
| 🇳🇬 **Naira balance** | See your balance in naira, or tap to switch to sats |
| ⚡ **Send and receive** | Lightning invoices, Lightning addresses and on-chain Bitcoin, with QR scanning |
| 📲 **Lightning address** | Your own `username@sabiwallet.xyz` address that anyone can pay |
| 🧾 **Bill payments** | Airtime, data, electricity (with your meter token) and cable TV |
| 💵 **Stable Balance** | Optionally keep received money in USDB, so its value follows the dollar instead of the Bitcoin price |
| 🛡️ **Backup and restore** | A 12-word recovery phrase, checked before the wallet counts as backed up. 12 and 24-word phrases can be restored |
| 🔒 **PIN and biometrics** | App lock with a 4-digit PIN that locks after repeated wrong tries, plus optional fingerprint or face unlock. Bigger payments need the PIN |
| 💬 **Nostr profile** | A social identity you own: profile, zaps and encrypted messages |
| 🔔 **Notifications** | Payment and bill alerts, with a switch for each kind |
| 🌍 **Languages** | English, Hausa and Yorùbá |

**Coming soon:** a marketplace built on Nostr (NIP-99) for buying and selling goods and services with sats. The Trade tab previews it.

---

## Download

| Platform | Link |
|----------|------|
| Android APK | [Latest release on GitHub](https://github.com/auwalrg8/Sabi/releases/latest) |
| Google Play | [Sabi Wallet on Google Play](https://play.google.com/store/apps/details?id=com.sabi.app) |
| iOS | Not available yet |

---

## Getting started

You need Flutter 3.38 (Dart 3.7 or later) and the Android SDK. **[SETUP.md](SETUP.md)** has the full steps from a fresh clone, including troubleshooting.

```bash
git clone https://github.com/auwalrg8/Sabi.git sabi_wallet
cd sabi_wallet
flutter pub get
```

The app imports a few config files that aren't committed because they hold API keys. Create each one from its committed template (SETUP.md step 3 has the copy commands):

| File | Holds | Template |
|------|-------|----------|
| `lib/config/breez_api_key.local.dart` | Breez SDK API key | `lib/config/breez_api_key.local.dart.example` |
| `lib/config/vtu_config.local.dart` | Bill payment (VTU) settings | `lib/config/vtu_config.local.dart.example` |
| `lib/firebase_options.dart` | Firebase client config | `lib/firebase_options.dart.example` |
| `android/app/google-services.json` | Firebase Android config | `android/app/google-services.json.example` |

The app builds and runs with the placeholder values. Push notifications and bill payments stay off until you add real ones. Then run:

```bash
flutter run
```

Never commit these files, a keystore or `android/key.properties`. They're listed in `.gitignore`.

### Checks

Run the same checks as CI before opening a pull request:

```bash
flutter analyze
flutter test
dart format lib test
```

### Releasing

`scripts/release.sh <version>` builds a signed release APK, verifies it, tags the version and publishes a GitHub release. It needs the release keystore and `android/key.properties` on your machine. See the Releasing section of [SETUP.md](SETUP.md).

---

## Project structure

```
lib/
├── main.dart                 # Entry point, start-up and app lock
├── config/                   # Build config and feature flags
├── core/
│   ├── constants/            # Colours and app constants
│   ├── services/             # Secure storage, PIN lockout, recovery-phrase security
│   ├── theme/                # Fonts, text styles, corner radii
│   ├── utils/
│   └── widgets/sabi/         # Sabi design system: cards, buttons, PIN pad, settings rows
├── features/
│   ├── auth/                 # Lock screen (PIN and biometrics)
│   ├── cashu/                # Ecash test wallet (hidden unless SABI_ECASH_BETA is set)
│   ├── home/                 # Home suggestions (back up, create a PIN)
│   ├── nostr/                # Nostr identity, profile and zaps
│   ├── onboarding/           # Create, back up and restore a wallet
│   ├── profile/              # Profile, settings, backup and recovery
│   ├── settings/             # Notification settings
│   ├── trade/                # Marketplace preview (coming soon)
│   ├── vtu/                  # Bill payments
│   └── wallet/               # Home, send, receive, transactions
├── l10n/                     # English, Hausa and Yorùbá strings
└── services/                 # Breez SDK, Firebase, Nostr, exchange rates, notifications
```

Outside `lib/`:

- `brand/`: the logo kit (SVG masters, PNGs, app icons, favicons) and the script that builds it. See [brand/README.md](brand/README.md) for usage rules.
- `assets/brand/`: the wordmark images the app draws.
- `docs/screenshots/`: the screenshots above.
- `scripts/release.sh`: builds, signs and publishes a release.

### Built with

| Technology | Used for |
|------------|----------|
| [Flutter](https://flutter.dev) | App UI |
| [Riverpod](https://riverpod.dev) | State management |
| [Breez SDK (Spark)](https://breez.technology) | Lightning and on-chain Bitcoin, Lightning addresses |
| [Nostr](https://nostr.com) | Social identity, zaps and messages |
| [Firebase Cloud Messaging](https://firebase.google.com/docs/cloud-messaging) | Push notifications |
| Hive and flutter_secure_storage | Local data and secrets |

---

## Contributing

Contributions from the Bitcoin and Flutter communities are welcome.

1. Read [CONTRIBUTING.md](CONTRIBUTING.md) for code style, tests and the pull request process.
2. Pick something from [docs/GOOD_FIRST_ISSUES.md](docs/GOOD_FIRST_ISSUES.md) or the [issue tracker](https://github.com/auwalrg8/Sabi/issues).
3. If you speak Hausa or Yorùbá, you can help by reviewing the translations in `lib/l10n/`.

---

## Community

- **Geyser Fund:** [support the project](https://geyser.fund/project/sabi-wallet)
- **GitHub:** [github.com/auwalrg8/Sabi](https://github.com/auwalrg8/Sabi)

---

## License

MIT License. See [LICENSE](LICENSE).

## Acknowledgments

- [Breez SDK](https://breez.technology/) for Lightning infrastructure
- [Nostr](https://nostr.com/) for the decentralized social protocol

---

<p align="center">
  <strong>Built with ❤️ in Kaduna, Nigeria 🇳🇬</strong>
</p>
