# Contributing to Sabi Wallet ⚡

Thank you for your interest in contributing to Sabi Wallet! We're building the most welcoming Bitcoin wallet for Africa, and we need your help.

## 🌍 Our Mission

Sabi Wallet aims to bring Bitcoin and Lightning payments to millions of Africans. Every contribution, no matter how small, helps make this vision a reality.

---

## 🚀 Getting Started

### Prerequisites

- Flutter SDK 3.16+
- Dart 3.2+
- Git
- Android Studio or VS Code with Flutter extensions
- (Optional) Xcode for iOS development

### Setup

```bash
# 1. Fork and clone the repository
git clone https://github.com/YOUR_USERNAME/sabi_wallet.git
cd sabi_wallet

# 2. Install dependencies
flutter pub get

# 3. Copy config templates
cp lib/config/vtu_config.local.dart.example lib/config/vtu_config.local.dart
cp lib/firebase_options.dart.example lib/firebase_options.dart

# 4. Run the app
flutter run
```

### Running Tests

```bash
# Run all tests
flutter test

# Run with coverage
flutter test --coverage

# Run a specific test file
flutter test test/wallet_model_test.dart
```

---

## 🏗️ Project Structure

```
lib/
├── features/          # Feature modules (follow Clean Architecture)
│   ├── feature_name/
│   │   ├── data/          # Data sources, repositories
│   │   ├── domain/        # Business logic, models
│   │   ├── presentation/  # UI (screens, widgets)
│   │   ├── providers/     # Riverpod state management
│   │   └── services/      # Feature-specific services
├── core/              # Shared utilities and widgets
├── services/          # Global services
└── l10n/              # Localization files
```

---

## 📝 Code Style Guide

### Naming Conventions

| Type | Convention | Example |
|------|------------|---------|
| Files | `snake_case` | `home_screen.dart` |
| Classes | `PascalCase` | `HomeScreen` |
| Variables | `camelCase` | `userName` |
| Constants | `camelCase` | `primaryColor` |
| Functions | `verbNoun` | `getUserProfile()` |
| Private members | `_prefixed` | `_isLoading` |

### File Organization

```dart
// 1. Imports (alphabetically sorted)
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:sabi_wallet/core/...';

// 2. Part directives (if any)

// 3. Constants

// 4. Classes/Widgets
class MyWidget extends StatelessWidget {
  // Constructor first
  const MyWidget({super.key});

  // Static members
  // Instance members
  // Build method last
}
```

### Best Practices

- ✅ Keep files under 500 lines (split if larger)
- ✅ One widget per file for screens
- ✅ Use `const` constructors where possible
- ✅ Add comments for complex logic
- ✅ Write tests for business logic
- ❌ Avoid god classes
- ❌ Don't commit commented-out code

---

## 🔌 Testing Lightning Payments

### Testnet Setup

1. The app uses Breez SDK which connects to real Lightning Network
2. For testing, use small amounts (100-1000 sats)
3. Get testnet sats from: https://signet.bc-2.jp/

---

## 🐛 Reporting Bugs

Please include:

1. **Description**: Clear description of the bug
2. **Steps to Reproduce**: Numbered steps
3. **Expected Behavior**: What should happen
4. **Actual Behavior**: What actually happens
5. **Screenshots**: If applicable
6. **Device Info**: Phone model, OS version, app version

---

## ✨ Submitting Changes

### Pull Request Process

1. **Fork** the repository
2. **Create a branch**: `git checkout -b feature/amazing-feature`
3. **Make changes** following our code style
4. **Test** your changes: `flutter test`
5. **Format** code: `dart format lib`
6. **Analyze**: `flutter analyze`
7. **Commit**: Use descriptive commit messages
8. **Push**: `git push origin feature/amazing-feature`
9. **Open PR**: Against `main` branch

### Commit Messages

Follow conventional commits:

```
feat: add new payment screen
fix: resolve crash on startup
docs: update README
style: format code
refactor: extract widget
test: add unit tests for recovery
```

### Secrets and security hygiene

- Never commit real keys, tokens, passwords or signing material. If one is
  committed by mistake, treat it as leaked and rotate it; deleting the file is
  not enough.
- These are gitignored at any path: `.env` and `.env.*`,
  `google-services.json`, `GoogleService-Info.plist`, `config/*.local.json`,
  `*.local.json`, `*.jks`, `*.keystore` and `key.properties`.
- To configure your local setup, copy the matching `*.example` template (for
  example `vercel-api/.env.example`, `android/key.properties.example`,
  `android/app/google-services.json.example`) to the real file name and fill
  it in locally. Only the `.example` files are tracked.
- CI runs [gitleaks](https://github.com/gitleaks/gitleaks) on every pull
  request and push to `main` (`.github/workflows/secret-scan.yml`) and fails if
  a new secret is found. Run it locally before pushing:

  ```bash
  gitleaks git --redact --no-banner .   # full git history
  gitleaks dir --redact --no-banner .   # current working tree
  ```

- Rules live in `.gitleaks.toml`. Accepted known findings are listed by
  fingerprint in `.gitleaksignore`; only add to it for confirmed false
  positives or already-rotated historical leaks.

---

## Releasing

Releases are cut by maintainers with `scripts/release.sh`. A CI workflow then
attaches a SHA-256 checksum (and, if needed, a signed APK) to the release.

### scripts/release.sh

```bash
scripts/release.sh <x.y.z>                # published as the Latest release
scripts/release.sh <x.y.z> --prerelease   # published as a pre-release
```

Requirements: `flutter`, `git`, `gh` and the Android SDK build-tools
(`aapt2`, `apksigner`).

The script stops before changing anything unless:

- `gh` is installed and logged in (`gh auth login`)
- the working tree is clean (no tracked changes, no untracked files under
  `lib/`, `android/` or `pubspec.yaml`) and you are on a branch, not a
  detached HEAD
- the branch is in sync with `origin/<branch>`
- the real config files exist and are not placeholders:
  `android/app/google-services.json`, `lib/firebase_options.dart` (no
  `YOUR_` values), `lib/config/breez_api_key.local.dart`,
  `lib/config/vtu_config.local.dart`
- `android/key.properties` exists and its `storeFile` points to an existing
  keystore (see `android/key.properties.example` and SETUP.md)
- the tag `v<x.y.z>` does not exist locally or on `origin`

It then:

1. Sets the pubspec version to `<x.y.z>+<current build number + 1>`.
2. Runs `flutter build apk --release` and verifies the APK with `aapt2` and
   `apksigner`: package `com.sabiwallet.app`, the new versionCode and versionName,
   and a valid signature.
3. Copies it to `../sabi_wallet-releases/sabi-wallet-<x.y.z>+<n>.apk`.
4. Commits the version bump, tags `v<x.y.z>`, and pushes the branch and tag.
5. Creates the GitHub release with generated notes plus the APK's SHA-256 and
   signing-certificate SHA-256, and uploads the APK.

If anything fails before the push, the version bump is reverted and nothing
is published.

### Release APK workflow

`.github/workflows/release-apk.yml` runs when a release is published, or
manually from the Actions tab with a `tag` input (e.g. `v1.0.8`):

- If the release already has an `.apk` (the normal case with
  `scripts/release.sh`), it is not rebuilt or replaced, so the checksum in the
  release notes stays valid. The workflow only uploads `<apk name>.sha256`.
- If the release has no APK, the workflow builds a signed release APK from the
  tagged commit, verifies it the same way as the script (package, version
  matching the tag, signature) and uploads `sabi-wallet-<x.y.z>+<n>.apk` and
  `sabi-wallet-<x.y.z>+<n>.apk.sha256`.

Check a download with:

```bash
sha256sum -c sabi-wallet-<x.y.z>+<n>.apk.sha256
```

The build path needs these repository secrets (Settings > Secrets and
variables > Actions). The workflow fails early and lists any that are missing.

| Secret | Contents |
|--------|----------|
| `ANDROID_KEYSTORE_BASE64` | Upload keystore, base64 |
| `ANDROID_KEYSTORE_PASSWORD` | `storePassword` from `android/key.properties` |
| `ANDROID_KEY_PASSWORD` | `keyPassword` |
| `ANDROID_KEY_ALIAS` | `keyAlias` |
| `GOOGLE_SERVICES_JSON_BASE64` | `android/app/google-services.json`, base64 |
| `FIREBASE_OPTIONS_DART_BASE64` | `lib/firebase_options.dart`, base64 |
| `BREEZ_API_KEY_LOCAL_DART_BASE64` | `lib/config/breez_api_key.local.dart`, base64 |
| `VTU_CONFIG_LOCAL_DART_BASE64` | `lib/config/vtu_config.local.dart`, base64 |

Produce the base64 values as single lines and paste them straight into the
secret, without printing them or saving them to a file:

```bash
base64 -w0 upload-keystore.jks | gh secret set ANDROID_KEYSTORE_BASE64
base64 -w0 android/app/google-services.json | gh secret set GOOGLE_SERVICES_JSON_BASE64
# same for the other *_BASE64 secrets; passwords and alias:
gh secret set ANDROID_KEYSTORE_PASSWORD   # prompts for the value
```

On macOS use `base64 -i <file>` (output is already a single line). Secrets
are not needed when every release is made with `scripts/release.sh`, since
that path only adds a checksum. The workflow deletes the keystore,
`android/key.properties` and the config files at the end of every run.

---

## 🏷️ Good First Issues

Look for issues labeled:
- `good first issue` - Perfect for newcomers
- `help wanted` - We need help with these
- `documentation` - Improve docs
- `ui-polish` - Design and UI improvements

---

## 🌐 Translations

Help us translate Sabi Wallet:

1. Find translation files in `lib/l10n/`
2. Add translations for your language
3. Test with: `flutter run --dart-define=LOCALE=ha` (Hausa)

Supported languages:
- English (en)
- Hausa (ha)
- Yoruba (yo)
- Igbo (ig)

---

## 💬 Community

- **GitHub Discussions**: Ask questions, share ideas
- **Issues**: Report bugs, request features
- **Nostr**: Follow project updates

---

## 📜 License

By contributing, you agree that your contributions will be licensed under the MIT License.

---

## 🙏 Thank You!

Every contributor is making Bitcoin more accessible in Africa. Your work matters!

<p align="center">
  <strong>Kaduna → Nigeria → Africa ⚡₦</strong>
</p>
