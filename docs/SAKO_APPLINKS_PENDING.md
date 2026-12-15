# Sako links: pending the new domain

Status: **pending** (written 15 Dec 2026, Sako week 3). The https claim link is
**not verified and does not work yet**. `sabiwallet.online` and `sabiwallet.xyz`
are **not being renewed** and must not be used. The new domain is chosen in
January 2027. Until then the app has a placeholder host that can never
resolve, and senders put plain Sako frames in texts, not links.

## What is in the app today

| Piece | Where | State |
|---|---|---|
| Android App Link filter (`https://<host>/s`, `autoVerify="true"`) | `android/app/src/main/AndroidManifest.xml`, on `.SakoInboundActivity` | Host is the manifest placeholder `${sakoAppLinkHost}` |
| The **one** host value for Android | `android/app/build.gradle.kts`: `manifestPlaceholders["sakoAppLinkHost"]` | `sako-app-link-host.invalid` (`.invalid` is reserved and never resolves) |
| The host for Dart (link building) | `lib/features/sako/domain/sako_links.dart`: `SakoLinks.appLinkHost` | `null` (no https links are built) |
| Custom scheme `sako://claim#SAKO1…` | Android manifest (same activity), iOS `Info.plist` `CFBundleURLTypes` | Works without a domain; any app can claim the same scheme, so it is for QR codes and the web fallback page only |
| iOS Universal Links (Associated Domains) | none | **Not added.** No entitlement, no `applinks:` entry, no fake domain |

`SakoInboundActivity` is disabled in the manifest and only enabled at runtime by
builds with `--dart-define=SABI_SAKO_BETA=true`. Whether Android verifies the
App Link of a component that was disabled at install time is **unverified**; if
not, re-run verification after enabling (commands below).

## When the domain exists: what to change

1. `android/app/build.gradle.kts`: set `manifestPlaceholders["sakoAppLinkHost"]`
   to the bare host (for example `example.org`, no scheme, no path).
2. `lib/features/sako/domain/sako_links.dart`: set `appLinkHost` to the same host.
3. `test/sako/sako_platform_config_test.dart` asserts the placeholder
   (`.invalid`, `null`). Update the test "App Link host is one placeholder, not
   a real domain" to assert the real host on both sides.
4. Host `/.well-known/assetlinks.json` (Android, template below).
5. iOS: host `/.well-known/apple-app-site-association` (template below), add
   `ios/Runner/Runner.entitlements` with
   `com.apple.developer.associated-domains = ["applinks:<host>"]`, set
   `CODE_SIGN_ENTITLEMENTS` for the Runner target in Xcode, enable the
   Associated Domains capability for the App ID in the Apple developer
   account, and handle `NSUserActivityTypeBrowsingWeb` in
   `AppDelegate.application(_:continue:restorationHandler:)` by passing
   `userActivity.webpageURL?.absoluteString` to `SakoInbox.shared.put(source:
   "link", text:)`.
6. A small fallback page at `https://<host>/s` for phones without Sabi: it
   must read the frame from the URL fragment **in the browser only** (the
   fragment is never sent to the server), offer "Copy" and "Get Sabi", and run
   **no analytics or third-party scripts** (the fragment is a bearer token).
7. Only then let senders put `https://<host>/s#SAKO1…` links in texts
   (`SakoMessage.linkFor(SakoLinks.appLinkBase!)`), after the device checks in
   `docs/SAKO_TEST_MATRIX.md` pass.

## `assetlinks.json` template (Android)

Serve at `https://<host>/.well-known/assetlinks.json` with HTTP 200, no
redirect, valid TLS, `Content-Type: application/json`.

```json
[
  {
    "relation": ["delegate_permission/common.handle_all_urls"],
    "target": {
      "namespace": "android_app",
      "package_name": "com.sabiwallet.app",
      "sha256_cert_fingerprints": [
        "REPLACE_WITH_SHA256_OF_THE_RELEASE_SIGNING_CERTIFICATE"
      ]
    }
  }
]
```

- `package_name` is the app's `applicationId` (`android/app/build.gradle.kts`).
- **Auwal fills in the fingerprint.** It is the SHA-256 of the certificate that
  signs the APK users install, written as 32 colon-separated uppercase hex
  pairs (`AB:CD:…`). For the GitHub release APK, read it from the release
  keystore on your own machine:
  `keytool -list -v -keystore <release keystore> -alias <alias>` (line
  "SHA256:"), or from a built APK: `apksigner verify --print-certs <apk>`. If
  the app is ever distributed through Google Play with Play App Signing, add
  the **app signing key** fingerprint from Play Console (Setup > App
  signing) as a second entry in the list.
- Never commit a keystore, `key.properties` or a real fingerprint list to this
  repo; the file lives on the website only. A fingerprint is not secret, but
  this repo does not need it.
- Optional, for testing debug builds only: a second fingerprint for the debug
  keystore (`~/.android/debug.keystore`). Remove it before the public beta.

Check after hosting (Android 12+ device with the flag-on build installed):

```bash
adb shell pm verify-app-links --re-verify com.sabiwallet.app
adb shell pm get-app-links com.sabiwallet.app      # expect: <host>: verified
```

and Google's checker:
`https://digitalassetlinks.googleapis.com/v1/statements:list?source.web.site=https://<host>&relation=delegate_permission/common.handle_all_urls`

## `apple-app-site-association` template (iOS)

Serve at `https://<host>/.well-known/apple-app-site-association` (no
extension), HTTP 200, no redirect, `Content-Type: application/json`.

```json
{
  "applinks": {
    "details": [
      {
        "appIDs": ["REPLACE_WITH_TEAM_ID.com.sabi.app"],
        "components": [
          { "/": "/s", "comment": "Sako claim link; the frame is in the fragment" }
        ]
      }
    ]
  }
}
```

`com.sabi.app` is the Runner `PRODUCT_BUNDLE_IDENTIFIER`; the Team ID is in
the Apple developer account (no team is set in the Xcode project today).

## Not claimed

Nothing here has been verified on a device or against a live domain. No
domain was registered or chosen in this work.
