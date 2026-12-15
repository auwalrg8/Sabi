# Setting up Sabi Wallet from a fresh clone

These steps take you from `git clone` to the app running on a device. They
assume no secrets: every private config file has a committed `.example`
template with placeholders, so the project builds without real keys.

## 1. Prerequisites

| Tool | Version | Notes |
|---|---|---|
| Flutter | 3.38.x stable (Dart 3.10+) | `pubspec.yaml` requires Dart `^3.7.2`; CI uses 3.38.3 |
| JDK | 17 | Needed by the Android Gradle Plugin |
| Android SDK | API 35, NDK `27.0.12077973` | Android Studio installs these; Gradle can download the NDK |
| Xcode + CocoaPods | latest | iOS only, macOS only |
| Node.js | 18+ | Only for `firebase/functions` or `vercel-api` |

Run `flutter doctor` and fix anything red before going further.

## 2. Clone and fetch dependencies

```bash
git clone https://github.com/auwalrg8/Sabi.git sabi_wallet
cd sabi_wallet
flutter pub get
```

`breez_sdk_spark_flutter` is pinned to an exact git commit in `pubspec.yaml`.
Upgrade it on purpose: change the hash, then re-test send, receive and
recovery.

## 3. Create local config files from the templates

The app imports some of these files directly, so it **will not compile**
until they exist. Copy each template once. `cp -n` never overwrites a file you
already have.

```bash
cp -n lib/config/breez_api_key.local.dart.example   lib/config/breez_api_key.local.dart
cp -n lib/config/vtu_config.local.dart.example      lib/config/vtu_config.local.dart
cp -n lib/firebase_options.dart.example             lib/firebase_options.dart
cp -n android/app/google-services.json.example      android/app/google-services.json
cp -n ios/Runner/GoogleService-Info.plist.example   ios/Runner/GoogleService-Info.plist
```

On Windows PowerShell, use `Copy-Item <template> <target>` for each line. Skip
any target that already exists. (Windows steps not yet verified.)

If you run `flutter analyze` before this step, it reports errors such as
`Target of URI doesn't exist: 'breez_api_key.local.dart'`. They go away once
the files exist.

| File (gitignored) | Required to build? | What goes in it |
|---|---|---|
| `lib/config/breez_api_key.local.dart` | Yes (can stay empty) | Breez API key. Empty means the key comes from `--dart-define=BREEZ_API_KEY=...` or the remote config worker |
| `lib/config/vtu_config.local.dart` | Yes (can stay empty) | VTU.ng credentials for airtime/data |
| `lib/firebase_options.dart` | Yes | Firebase client config (`flutterfire configure` generates the real one) |
| `android/app/google-services.json` | Yes (Android) | Firebase Android config. `package_name` must be `com.sabiwallet.app` |
| `ios/Runner/GoogleService-Info.plist` | Yes (iOS) | Firebase iOS config |
| `android/key.properties` | Release builds only | Upload-keystore details (see `android/key.properties.example`) |
| `config/firebase-service-account.local.json` | No | Admin credentials for server-side scripts |
| `vercel-api/.env.local` | No | Push-notification backend env (see `vercel-api/.env.example`) |

With the placeholder values the app builds and runs. Push notifications and
VTU stay off until you add real values. **Never commit the real files.**

## 4. Run

```bash
flutter run --dart-define=BREEZ_API_KEY=your_key   # or put the key in breez_api_key.local.dart
```

`android/app/build.gradle.kts` lists only **arm64-v8a** in `abiFilters`.
However, both a local debug build and the published v1.0.8 release APK also
contain `armeabi-v7a` and `x86_64` native libraries, including the Breez
library. Running the app on an emulator or device was not tested during this
check (from a Linux machine on 8 Dec 2026); a physical arm64 Android phone is
the usual target.

The native Breez library is normally downloaded precompiled by cargokit. You
only need a Rust toolchain if that download is unavailable (CI installs one
as a fallback).

## 5. Check your work (same as CI)

```bash
flutter analyze
flutter test
flutter build apk --debug
```

`.github/workflows/ci.yml` runs these on every push and pull request, using
the `.example` templates above. On a fresh clone (checked on Linux with
Flutter 3.38.3) `flutter analyze` reports only info-level lints, no errors;
use `flutter analyze --no-fatal-infos` if you want those not to fail the
command.

## Optional: backend services

- **Firebase functions:** `cd firebase/functions && npm ci && npm run build`.
  `node_modules/` is not committed.
- **Vercel push API:** `cd vercel-api && npm install`, copy `.env.example` to
  `.env.local`, then fill in the service-account values. `vercel-api/` has no
  committed `package-lock.json`, so `npm install` resolves fresh dependency
  versions each time and leaves an untracked `package-lock.json` behind.

## Troubleshooting

- **`NDK at .../ndk/27.0.12077973 did not have a source.properties file`**:
  the NDK download was interrupted. Delete that folder and build again; Gradle
  downloads it fresh.
- **`Target of URI doesn't exist: 'breez_api_key.local.dart'`** (or a similar
  file): you skipped step 3.
- **Gradle error about `google-services.json` / no matching client**: the
  `package_name` in that file must be `com.sabiwallet.app`.
- **`git status` shows changes you didn't make after `flutter pub get`**, in
  generated desktop plugin registrants (`macos/Flutter`, `linux/flutter`,
  `windows/flutter`, e.g. `macos/Flutter/GeneratedPluginRegistrant.swift`):
  the Flutter tool rewrote them. Don't commit them. `scripts/release.sh`
  already ignores those paths.

## Releasing

Signed release APKs are built locally, so the upload keystore never leaves
your machine:

```bash
scripts/release.sh 1.0.8               # published as the Latest release
scripts/release.sh 1.0.8 --prerelease  # published as a pre-release
```

The script refuses to run with uncommitted changes or placeholder config. It
bumps the build number, builds and verifies the signed APK, commits and tags
`v1.0.8`, pushes, and creates the GitHub release with the APK attached. A
copy of each APK is kept in `../sabi_wallet-releases/`. Requires `gh auth
login` and the real config files plus `android/key.properties` from step 3.
A CI workflow then adds a SHA-256 checksum file to the release; see
"Releasing" in CONTRIBUTING.md.
