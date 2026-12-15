import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/sako/data/sako_pending_claim_store.dart';
import 'package:sabi_wallet/features/sako/domain/sako_dleq.dart';
import 'package:sabi_wallet/features/cashu/presentation/providers/cashu_providers.dart';
import 'package:sabi_wallet/features/sako/data/sako_platform_inbound.dart';
import 'package:sabi_wallet/features/sako/data/sako_transfer_store.dart';
import 'package:sabi_wallet/features/sako/domain/sako_inbound.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_providers.dart';
import 'package:sako/sako.dart';

import '../cashu/ecash_test_fakes.dart';
import 'sako_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(SakoPlatformInbound.channelName);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late List<MethodCall> calls;
  late List<Map<String, String>> pending;

  setUp(() {
    calls = [];
    pending = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'takePending':
          return pending.isEmpty ? null : pending.removeAt(0);
        case 'setInboundEnabled':
          return (call.arguments as Map)['enabled'];
      }
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  /// The native side pinging Dart.
  Future<void> ping() => messenger.handlePlatformMessage(
    SakoPlatformInbound.channelName,
    const StandardMethodCodec().encodeMethodCall(
      const MethodCall('inboundAvailable'),
    ),
    (_) {},
  );

  group('SakoPlatformInbound', () {
    test('takePending maps share and link', () async {
      final p = SakoPlatformInbound();
      pending.addAll([
        {'source': 'share', 'text': 'a'},
        {'source': 'link', 'text': 'b'},
      ]);
      expect((await p.takePending())!.source, SakoInboundSource.share);
      final link = (await p.takePending())!;
      expect(link.source, SakoInboundSource.link);
      expect(link.text, 'b');
      expect(await p.takePending(), isNull);
    });

    test('listen: cold-start text first, then each ping', () async {
      final p = SakoPlatformInbound();
      final got = <String>[];
      pending.add({'source': 'link', 'text': 'cold'});
      await p.listen((t) async => got.add(t.text));
      pending.add({'source': 'share', 'text': 'warm'});
      await ping();
      await pumpEventQueue();
      expect(got, ['cold', 'warm']);
      p.stop();
    });

    test('setEnabled sends the switch (Android)', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await SakoPlatformInbound().setEnabled(true);
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await SakoPlatformInbound().setEnabled(true);
      debugDefaultTargetPlatformOverride = null;
      expect(calls.map((c) => c.arguments), [
        {'enabled': true},
      ]);
    });

    test('a missing native side is not an error', () async {
      messenger.setMockMethodCallHandler(channel, null);
      expect(await SakoPlatformInbound().takePending(), isNull);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await SakoPlatformInbound().setEnabled(false);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('bootstrap', () {
    ProviderContainer app({
      required bool enabled,
      required EcashHarness h,
      SakoTransferStore? store,
    }) {
      final c = ProviderContainer(
        overrides: [
          sakoEnabledProvider.overrideWithValue(enabled),
          sakoPendingClaimStoreProvider.overrideWithValue(
            InMemorySakoPendingClaimStore(),
          ),
          sakoMintKeysStoreProvider.overrideWithValue(
            InMemorySakoMintKeysStore(),
          ),
          sakoTransferStoreProvider.overrideWithValue(
            store ?? InMemorySakoTransferStore(),
          ),
          ecashServiceProvider.overrideWith((ref) => h.service),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    test(
      'flag off: only resets the Android switch, never reads text',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final frame =
            SakoEncoder()
                .encodeToken(syntheticToken('testmint_shaped_1sat'))
                .frames
                .single;
        pending.add({'source': 'link', 'text': 'sako://claim#$frame'});
        final c = app(enabled: false, h: EcashHarness());
        c.read(sakoInboundBootstrapProvider);
        await pumpEventQueue();
        await ping();
        await pumpEventQueue();
        expect(calls.map((c) => c.method), ['setInboundEnabled']);
        expect(calls.single.arguments, {'enabled': false});
        expect(pending, hasLength(1), reason: 'never taken');
        expect(c.read(sakoReceiveControllerProvider).candidate, isNull);
      },
    );

    test(
      'flag on: enables, forwards a cold-start link to the receive controller',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final h = EcashHarness();
        final frame =
            SakoEncoder()
                .encodeToken(syntheticToken('testmint_shaped_1sat'))
                .frames
                .single;
        pending.add({'source': 'link', 'text': 'sako://claim#$frame'});
        final c = app(enabled: true, h: h);
        c.read(sakoInboundBootstrapProvider);
        await pumpEventQueue();
        expect(calls.first.method, 'setInboundEnabled');
        expect(calls.first.arguments, {'enabled': true});
        final r = c.read(sakoReceiveControllerProvider);
        expect(r.lastResult!.completed.single.source, SakoInboundSource.link);
        // The fake wallet cannot read a real-shaped synthetic token: it is
        // reported, not claimed.
        expect(r.candidate, isNull);
        expect(await h.service.balance(), 0);
      },
    );
  });
}
