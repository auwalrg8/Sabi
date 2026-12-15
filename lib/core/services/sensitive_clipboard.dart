import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';

/// The platform clipboard, as [SensitiveClipboard] needs it. Tests use a
/// fake.
abstract class ClipboardPort {
  /// Put [text] on the clipboard, marked sensitive where the platform
  /// supports it (Android 13+ then hides it from the clipboard preview).
  Future<void> setSensitive(String text);

  /// The clipboard's text, or null when it can't be read (e.g. Android
  /// blocks reads while the app is in the background).
  Future<String?> getText();

  /// Clear the clipboard if it still holds what [setSensitive] put there.
  Future<void> clear();
}

/// [ClipboardPort] over the platform. On Android the native side
/// (`MainActivity.kt`) labels the clip and sets `EXTRA_IS_SENSITIVE`, and
/// only clears a clip that still carries Sabi's label.
class PlatformClipboardPort implements ClipboardPort {
  const PlatformClipboardPort();

  static const _channel = MethodChannel('com.sabiwallet.app/background');

  bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<void> setSensitive(String text) async {
    if (_android) {
      try {
        await _channel.invokeMethod('copySensitive', {'text': text});
        return;
      } catch (e) {
        // Never log the text itself.
        LoggerService.warn('Sensitive copy unavailable: ${e.runtimeType}');
      }
    }
    await Clipboard.setData(ClipboardData(text: text));
  }

  @override
  Future<String?> getText() async {
    try {
      return (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> clear() async {
    if (_android) {
      try {
        await _channel.invokeMethod('clearSensitiveClipboard');
        return;
      } catch (_) {}
    }
    await Clipboard.setData(const ClipboardData(text: ''));
  }
}

/// Copies secrets (the recovery phrase) and clears them again after
/// [clearAfter], unless the user has copied something else meanwhile.
/// Lives as long as the app (a provider), so the timer keeps running after
/// the screen that copied is closed.
class SensitiveClipboard {
  SensitiveClipboard(this._port, {this.clearAfter = const Duration(seconds: 60)});

  final ClipboardPort _port;
  final Duration clearAfter;
  Timer? _timer;

  /// Whether a clear is scheduled.
  bool get pendingClear => _timer?.isActive ?? false;

  Future<void> copy(String text) async {
    _timer?.cancel();
    await _port.setSensitive(text);
    _timer = Timer(clearAfter, () => _clearIfStill(text));
  }

  Future<void> _clearIfStill(String text) async {
    _timer = null;
    final now = await _port.getText();
    // Something else was copied since: leave it alone. When the clipboard
    // can't be read, the port only clears a clip that is still Sabi's.
    if (now != null && now != text) return;
    await _port.clear();
  }

  void dispose() => _timer?.cancel();
}

final clipboardPortProvider = Provider<ClipboardPort>(
  (ref) => const PlatformClipboardPort(),
);

final sensitiveClipboardProvider = Provider<SensitiveClipboard>((ref) {
  final clipboard = SensitiveClipboard(ref.watch(clipboardPortProvider));
  ref.onDispose(clipboard.dispose);
  return clipboard;
});
