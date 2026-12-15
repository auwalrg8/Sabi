import 'package:flutter/foundation.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/features/sako/domain/sms_uri.dart';
import 'package:sako/sako.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens the phone's SMS app with a pre-filled text. No SMS permission:
/// the user presses Send there.
abstract class SmsComposer {
  /// Which `sms:` dialect this platform understands.
  SmsUriFlavor get flavor;

  /// Opens [uri]. False when no app handled it (offer copy or share).
  Future<bool> open(Uri uri);
}

/// [SmsComposer] through `url_launcher` (an `ACTION_VIEW` intent on
/// Android, the Messages app on iOS).
class UrlLauncherSmsComposer implements SmsComposer {
  const UrlLauncherSmsComposer();

  @override
  SmsUriFlavor get flavor =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS
          ? SmsUriFlavor.ios
          : SmsUriFlavor.android;

  @override
  Future<bool> open(Uri uri) async {
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (e) {
      // The URI holds a bearer token: log only the error type.
      LoggerService.warn('SMS app could not be opened: ${e.runtimeType}');
      return false;
    }
  }
}

/// The default [SakoSmsGateway]: today's behaviour. Opens the phone's SMS app
/// through [composer] with the text filled in; the person presses Send. No SMS
/// permission, no network, no credentials.
SakoSmsGateway sakoIntentGatewayFor(SmsComposer composer) => SakoIntentGateway(
  open:
      (to, body) => composer.open(
        SmsUri.buildUri(
          recipient: to.isEmpty ? null : to,
          body: body,
          flavor: composer.flavor,
        ),
      ),
);

/// The system share sheet (WhatsApp, Telegram, email, ... as fallbacks).
abstract class SakoShareSheet {
  Future<void> shareText(String text);
}

class SharePlusShareSheet implements SakoShareSheet {
  const SharePlusShareSheet();

  @override
  Future<void> shareText(String text) =>
      SharePlus.instance.share(ShareParams(text: text));
}
