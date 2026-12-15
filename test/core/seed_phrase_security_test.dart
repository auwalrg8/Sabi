import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/core/services/seed_phrase_security.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.sabiwallet.app/background');
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return true;
        });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('Android and iOS call setSecureScreen on the shared channel', () async {
    for (final p in [TargetPlatform.android, TargetPlatform.iOS]) {
      debugDefaultTargetPlatformOverride = p;
      await SeedPhraseSecurity.enableSecureScreen();
      await SeedPhraseSecurity.disableSecureScreen();
    }
    expect(calls.map((c) => '${c.method} ${(c.arguments as Map)['secure']}'), [
      'setSecureScreen true',
      'setSecureScreen false',
      'setSecureScreen true',
      'setSecureScreen false',
    ]);
  });

  test('other platforms and web are a no-op', () async {
    for (final p in [
      TargetPlatform.linux,
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.fuchsia,
    ]) {
      debugDefaultTargetPlatformOverride = p;
      await SeedPhraseSecurity.enableSecureScreen();
      expect(SeedPhraseSecurity.supportsSecureScreen(p), isFalse);
    }
    expect(calls, isEmpty);
    expect(
      SeedPhraseSecurity.supportsSecureScreen(TargetPlatform.iOS, web: true),
      isFalse,
    );
  });

  test('a missing native handler does not throw', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await SeedPhraseSecurity.enableSecureScreen();
  });
}
