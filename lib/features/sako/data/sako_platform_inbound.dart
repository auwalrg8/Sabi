import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/features/sako/domain/sako_inbound.dart';

/// Text handed over by the platform: a tapped link or a share.
typedef SakoPlatformText = ({String text, SakoInboundSource source});

/// The native side of inbound Sako text (`com.sabiwallet.app/sako_inbound`).
///
/// - Android: `SakoInboundActivity` (share sheet, `sako:` links, the pending
///   App Link) puts the text into `SakoInbox`; MainActivity pings Dart with
///   `inboundAvailable` and Dart fetches it with `takePending`.
///   `setInboundEnabled` turns that activity on or off.
/// - iOS: `AppDelegate` receives `sako:` URLs the same way. There is no
///   share extension (deferred) and no Universal Link yet (domain pending).
///
/// Never logs the text.
class SakoPlatformInbound {
  SakoPlatformInbound({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const channelName = 'com.sabiwallet.app/sako_inbound';

  final MethodChannel _channel;

  /// Android: enable or disable the share target and link filters. Errors
  /// (no plugin in tests, other platforms) are ignored.
  Future<void> setEnabled(bool enabled) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<bool>('setInboundEnabled', {
        'enabled': enabled,
      });
    } catch (e) {
      LoggerService.warn('Sako inbound switch unavailable: ${e.runtimeType}');
    }
  }

  /// The pending text, if any (removed on the native side).
  Future<SakoPlatformText?> takePending() async {
    try {
      final m = await _channel.invokeMapMethod<String, String>('takePending');
      final text = m?['text'];
      if (text == null || text.isEmpty) return null;
      final source =
          m?['source'] == 'share'
              ? SakoInboundSource.share
              : SakoInboundSource.link;
      return (text: text, source: source);
    } catch (e) {
      LoggerService.warn('Sako inbound unavailable: ${e.runtimeType}');
      return null;
    }
  }

  /// Calls [onText] for every text the platform hands over from now on, and
  /// once for a text that arrived before (cold start from a link or share).
  Future<void> listen(Future<void> Function(SakoPlatformText) onText) async {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'inboundAvailable') await _drain(onText);
      return null;
    });
    await _drain(onText);
  }

  /// Stops listening.
  void stop() => _channel.setMethodCallHandler(null);

  Future<void> _drain(Future<void> Function(SakoPlatformText) onText) async {
    final t = await takePending();
    if (t != null) await onText(t);
  }
}
