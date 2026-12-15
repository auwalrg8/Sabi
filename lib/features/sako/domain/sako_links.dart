/// Links that open Sabi on a Sako claim (spec "Mode L").
///
/// The frame travels in the URL fragment (`#SAKO1...`), which browsers and
/// apps do not send to a web server.
library;

abstract final class SakoLinks {
  /// Custom scheme registered on Android (AndroidManifest.xml,
  /// SakoInboundActivity) and iOS (Info.plist CFBundleURLTypes).
  ///
  /// Any app can register the same scheme, and SMS apps rarely turn custom
  /// schemes into tappable links, so this is for QR codes and the web
  /// fallback page, not the main SMS flow.
  static const String scheme = 'sako';

  /// `sako://claim`: base for `SakoMessage.linkFor`.
  static final Uri customSchemeBase = Uri.parse('$scheme://claim');

  /// Host of the verified https App Link / Universal Link: **null until the
  /// new domain is chosen (January 2027)**. sabiwallet.online and
  /// sabiwallet.xyz are not being renewed and must not be used. Android's
  /// manifest uses the `sakoAppLinkHost` placeholder in
  /// android/app/build.gradle.kts (currently `sako-app-link-host.invalid`);
  /// set both together. See docs/SAKO_APPLINKS_PENDING.md.
  static const String? appLinkHost = null;

  /// Path of the App Link (manifest `android:path="/s"`).
  static const String appLinkPath = '/s';

  /// `https://<host>/s`, or null while the domain is pending. Senders must
  /// not put https claim links in texts until this is non-null and the
  /// domain serves assetlinks.json / apple-app-site-association.
  static Uri? get appLinkBase =>
      appLinkHost == null
          ? null
          : Uri(scheme: 'https', host: appLinkHost, path: appLinkPath);
}
