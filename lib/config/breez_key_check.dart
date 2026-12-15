import 'dart:convert';

/// Why a Breez API key can be rejected before it ever reaches the SDK.
///
/// Breez API keys are base64 of a DER certificate (they start with "MII"
/// and are several hundred characters long). A key cut short by a paste,
/// a line break or a secret store decodes to fewer bytes than its own DER
/// header declares, and the SDK then fails to connect with an error that
/// looks like a network problem. This check never returns or logs the key.
class BreezKeyCheck {
  const BreezKeyCheck._();

  /// Null when the key looks usable, otherwise a short reason that is safe
  /// to show or log (it only contains lengths, never the key).
  static String? problem(String key) {
    final k = key.trim();
    final n = k.length;
    if (k.isEmpty) return 'the Breez API key is empty';
    if (!RegExp(r'^[A-Za-z0-9+/]+={0,2}$').hasMatch(k)) {
      return 'the Breez API key is not plain base64 ($n characters)';
    }
    final whole = n ~/ 4 * 4;
    final List<int> bytes;
    try {
      bytes = base64.decode(k.substring(0, whole));
    } catch (_) {
      return 'the Breez API key is not valid base64 ($n characters)';
    }
    if (bytes.length < 4 || bytes[0] != 0x30) return null; // not a DER key
    final int headerLen;
    final int bodyLen;
    final b1 = bytes[1];
    if (b1 < 0x80) {
      headerLen = 2;
      bodyLen = b1;
    } else if (b1 == 0x81) {
      headerLen = 3;
      bodyLen = bytes[2];
    } else if (b1 == 0x82) {
      headerLen = 4;
      bodyLen = (bytes[2] << 8) | bytes[3];
    } else {
      return null;
    }
    final declared = headerLen + bodyLen;
    final pad = k.endsWith('==') ? 2 : (k.endsWith('=') ? 1 : 0);
    final actual = n * 3 ~/ 4 - pad;
    if (actual < declared) {
      return 'the Breez API key looks cut short: $n characters decode to '
          'about $actual bytes but its own header says $declared';
    }
    return null;
  }
}
