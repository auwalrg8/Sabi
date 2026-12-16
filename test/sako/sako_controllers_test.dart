import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/sako/data/sako_pending_claim_store.dart';
import 'package:sabi_wallet/features/sako/domain/sako_dleq.dart';
import 'package:sabi_wallet/features/sako/domain/sako_pending_claims.dart';
import 'package:sabi_wallet/core/services/sensitive_clipboard.dart';
import 'package:sabi_wallet/features/cashu/data/fake_cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/presentation/providers/cashu_providers.dart';
import 'package:sabi_wallet/features/sako/application/sako_receive_controller.dart';
import 'package:sabi_wallet/features/sako/application/sako_send_controller.dart';
import 'package:sabi_wallet/features/sako/data/sako_outbound.dart';
import 'package:sabi_wallet/features/sako/data/sako_transfer_store.dart';
import 'package:sabi_wallet/features/sako/domain/sako_inbound.dart';
import 'package:sabi_wallet/features/sako/domain/sako_lock.dart';
import 'package:sabi_wallet/features/sako/domain/sako_send_flow.dart';
import 'package:sabi_wallet/features/sako/domain/sms_uri.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_providers.dart';
import 'package:sako/sako.dart';

import '../cashu/ecash_test_fakes.dart';

class FakeComposer implements SmsComposer {
  FakeComposer({this.flavor = SmsUriFlavor.android});

  @override
  final SmsUriFlavor flavor;
  final List<Uri> opened = [];
  bool works = true;

  @override
  Future<bool> open(Uri uri) async {
    opened.add(uri);
    return works;
  }

  /// The pre-filled text of the n-th launch (Android flavour).
  String bodyOf(int i) => opened[i].queryParameters['body']!;
}

class FakeShare implements SakoShareSheet {
  final List<String> shared = [];

  @override
  Future<void> shareText(String text) async => shared.add(text);
}

class FakeClipboard implements ClipboardPort {
  String? text;
  int reads = 0;

  @override
  Future<void> setSensitive(String t) async => text = t;

  @override
  Future<String?> getText() async {
    reads++;
    return text;
  }

  @override
  Future<void> clear() async => text = null;
}

class ExplodingStore implements SakoTransferStore {
  @override
  Future<String?> read() => throw StateError('store read');

  @override
  Future<void> write(String? json) => throw StateError('store write');
}

/// One phone: an ecash harness plus the Sako providers over fakes.
class Phone {
  Phone(
    this.h, {
    bool enabled = true,
    SakoTransferStore? store,
    SmsUriFlavor flavor = SmsUriFlavor.android,
  }) : composer = FakeComposer(flavor: flavor),
       store = store ?? InMemorySakoTransferStore() {
    container = ProviderContainer(
      overrides: [
        sakoEnabledProvider.overrideWithValue(enabled),
        sakoPendingClaimStoreProvider.overrideWithValue(
          InMemorySakoPendingClaimStore(),
        ),
        sakoMintKeysStoreProvider.overrideWithValue(
          InMemorySakoMintKeysStore(),
        ),
        sakoTransferStoreProvider.overrideWithValue(this.store),
        smsComposerProvider.overrideWithValue(composer),
        sakoShareSheetProvider.overrideWithValue(share),
        sakoSendControllerProvider.overrideWith(
          (ref) => SakoSendController(
            enabled: enabled,
            composer: composer,
            shareSheet: share,
            clipboard: ref.watch(sensitiveClipboardProvider),
            ecashService: () async => h.service,
            maxFrameChars: 40,
          ),
        ),
        clipboardPortProvider.overrideWithValue(clipboard),
        ecashServiceProvider.overrideWith((ref) => h.service),
      ],
    );
    addTearDown(container.dispose);
  }

  final EcashHarness h;
  final FakeComposer composer;
  final FakeShare share = FakeShare();
  final FakeClipboard clipboard = FakeClipboard();
  final SakoTransferStore store;
  late final ProviderContainer container;

  SakoSendController get send =>
      container.read(sakoSendControllerProvider.notifier);
  SakoSendState get sendState => container.read(sakoSendControllerProvider);
  SakoReceiveController get receive =>
      container.read(sakoReceiveControllerProvider.notifier);
  SakoReceiveState get receiveState =>
      container.read(sakoReceiveControllerProvider);
}

/// Sends every part through the fake SMS app, returns the pre-filled texts.
Future<List<String>> sendAll(Phone p) async {
  final bodies = <String>[];
  while (p.sendState.flow!.phase == SakoSendPhase.ready) {
    final before = p.composer.opened.length;
    await p.send.openCurrentPart();
    bodies.add(p.composer.bodyOf(before));
    p.send.confirmSent();
  }
  return bodies;
}

void main() {
  test('the flag is off by default', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(c.read(sakoEnabledProvider), isFalse);
  });

  group('send and claim end to end (fake wallets, synthetic tokens)', () {
    test('parts over share, clipboard and link, then claim once', () async {
      final ledger = FakeCashuLedger();
      final alice = Phone(EcashHarness(ledger: ledger));
      final bob = Phone(EcashHarness(ledger: ledger));
      await alice.h.service.mintFromLightning(1000);
      final token = FakeCashuWallet.toSakoShape(
        await alice.h.service.createToken(400),
      );

      alice.send.prepare(
        token,
        recipient: '+234 803 123 4567',
        mode: SakoMode.parts,
      );
      final s = alice.sendState;
      expect(s.recipient, '+2348031234567');
      final n = s.flow!.total;
      expect(n, greaterThanOrEqualTo(3));
      expect(s.mode, SakoMode.parts);
      expect(s.segmentCount, n);
      expect(s.flow!.stepLabel, 'Send part 1 of $n');

      final bodies = await sendAll(alice);
      expect(alice.sendState.flow!.phase, SakoSendPhase.finished);
      expect(bodies, hasLength(n));
      for (final uri in alice.composer.opened) {
        expect(uri.scheme, 'sms');
        expect(uri.path, '+2348031234567');
        expect(uri.toString(), contains('?body=SAKO1.'));
      }

      // Bob: last part shared, first pasted, the rest via links.
      await bob.receive.receive(bodies.last, SakoInboundSource.share);
      bob.clipboard.text = 'Part 1: ${bodies.first}';
      await bob.receive.pasteFromClipboard();
      final p = bob.receiveState.pending.single;
      expect(p.received, [1, n]);
      expect(bob.receiveState.status, SakoClaimStatus.none);
      for (var i = 1; i < n - 1; i++) {
        await bob.receive.receive(
          'sako://claim#${bodies[i]}',
          SakoInboundSource.link,
        );
      }
      final r = bob.receiveState;
      expect(r.pending, isEmpty);
      expect(r.status, SakoClaimStatus.ready, reason: 'never auto-claimed');
      expect(r.candidate!.amountSats, 400);
      expect(r.candidate!.mintAllowed, isTrue);
      expect(await bob.h.service.balance(), 0);

      await bob.receive.claim();
      expect(bob.receiveState.status, SakoClaimStatus.claimed);
      expect(bob.receiveState.claimedSats, 400);
      expect(await bob.h.service.balance(), 400);
      expect((await bob.h.service.history()).single.amountSats, 400);
      expect((bob.store as InMemorySakoTransferStore).value, isNull);

      // The same texts again: readable, but the mint says it was spent.
      await bob.receive.dismiss();
      await bob.receive.receive(bodies.join('\n'), SakoInboundSource.clipboard);
      expect(bob.receiveState.status, SakoClaimStatus.ready);
      await bob.receive.claim();
      expect(bob.receiveState.status, SakoClaimStatus.failed);
      expect(bob.receiveState.message, contains('already claimed'));
      await bob.receive.claim();
      expect(bob.receiveState.status, SakoClaimStatus.failed);
      expect(await bob.h.service.balance(), 400);
    });

    test('iOS flavour pre-fills sms:<number>&body=', () async {
      final p = Phone(EcashHarness(), flavor: SmsUriFlavor.ios);
      p.send.prepare(
        FakeCashuWallet.toSakoShape(
          '${FakeCashuWallet.tokenPrefix}eyJpZCI6IngiLCJhbW91bnQiOjF9',
        ),
        recipient: '08031234567',
      );
      await p.send.openCurrentPart();
      expect(
        p.composer.opened.single.toString(),
        startsWith('sms:08031234567&body=SAKO1.'),
      );
    });
  });

  group('send controller', () {
    test(
      'createAndPrepare uses the ecash service; a raw token is still sent',
      () async {
        final p = Phone(EcashHarness());
        await p.h.service.mintFromLightning(1000);
        await p.send.createAndPrepare(250);
        final s = p.sendState;
        expect(s.amountSats, 250);
        expect(await p.h.service.balance(), 750);
        // The fake's token is not cashuA/B: carried as it is, never lost.
        expect(s.flow!.total, 1);
        expect(s.flow!.currentText, startsWith(FakeCashuWallet.tokenPrefix));
        expect(s.toString(), isNot(contains(FakeCashuWallet.tokenPrefix)));
      },
    );

    test('a bad number never creates a token', () async {
      final p = Phone(EcashHarness());
      await p.h.service.mintFromLightning(1000);
      await p.send.createAndPrepare(250, recipient: '0803&body=x');
      expect(p.sendState.error, contains('phone number'));
      expect(p.sendState.flow, isNull);
      expect(await p.h.service.balance(), 1000);
    });

    group('receiver lock (SAKO_NUT_DRAFT section 4)', () {
      const key =
          '03aabbccddeeff00112233445566778899aabbccddeeff00112233445566778899';

      test('a request with a P2PK key: the token is locked to it', () async {
        final p = Phone(EcashHarness());
        await p.h.service.mintFromLightning(1000);
        await p.send.createAndPrepare(
          0,
          paymentRequest:
              const SakoPaymentRequest(
                amount: 120,
                unit: 'sat',
                lockKind: 'P2PK',
                lockData: key,
                transports: [
                  PaymentTransport(type: 'sms', target: '+2348030000000'),
                ],
              ).encode(),
        );
        final s = p.sendState;
        expect(s.error, isNull);
        expect(s.lock, SakoLock.locked);
        expect(s.amountSats, 120);
        expect(s.recipient, '+2348030000000');
        expect(await p.h.service.balance(), 880);
        // Nobody without the receiver's key can take it, not even the sender.
        await expectLater(
          p.h.service.redeemToken(s.flow!.currentText),
          throwsA(anything),
        );
        expect(await p.h.service.balance(), 880);
      });

      test(
        'a request without a lock key: plain token, and it says so',
        () async {
          final p = Phone(EcashHarness());
          await p.h.service.mintFromLightning(1000);
          await p.send.createAndPrepare(
            100,
            paymentRequest: const SakoPaymentRequest(unit: 'sat').encode(),
          );
          expect(p.sendState.error, isNull);
          expect(p.sendState.lock, SakoLock.bearer);
          expect(await p.h.service.balance(), 900);
        },
      );

      test('no request: plain token, as before', () async {
        final p = Phone(EcashHarness());
        await p.h.service.mintFromLightning(1000);
        await p.send.createAndPrepare(100);
        expect(p.sendState.lock, SakoLock.bearer);
      });

      test('refusals never create a token', () async {
        for (final req in [
          'not a request',
          const SakoPaymentRequest(lockKind: 'HTLC', lockData: 'ab').encode(),
          const SakoPaymentRequest(amount: 50).encode(),
          const SakoPaymentRequest(
            mints: ['https://other-mint.invalid'],
            lockKind: 'P2PK',
            lockData: key,
          ).encode(),
        ]) {
          final p = Phone(EcashHarness());
          await p.h.service.mintFromLightning(1000);
          await p.send.createAndPrepare(100, paymentRequest: req);
          expect(p.sendState.error, isNotNull, reason: req);
          expect(p.sendState.flow, isNull);
          expect(await p.h.service.balance(), 1000);
        }
      });
    });

    test('createAndPrepare reports wallet errors', () async {
      final p = Phone(EcashHarness());
      await p.send.createAndPrepare(250);
      expect(p.sendState.error, contains('Not enough ecash'));
      expect(p.sendState.flow, isNull);
    });

    test('no SMS app: notice, same part still ready', () async {
      final p = Phone(EcashHarness());
      p.composer.works = false;
      p.send.prepare(
        FakeCashuWallet.toSakoShape(
          '${FakeCashuWallet.tokenPrefix}eyJpZCI6IngiLCJhbW91bnQiOjF9',
        ),
      );
      await p.send.openCurrentPart();
      expect(p.sendState.notice, SakoSendNotice.noSmsApp);
      expect(p.sendState.flow!.phase, SakoSendPhase.ready);
    });

    test('copy and share a part or the whole block', () async {
      final p = Phone(EcashHarness());
      final token = FakeCashuWallet.toSakoShape(
        '${FakeCashuWallet.tokenPrefix}${'eyJpZCI6IngiLCJhbW91bnQiOjF9' * 8}',
      );
      p.send.prepare(token, mode: SakoMode.parts);
      final flow = p.sendState.flow!;
      expect(flow.total, greaterThan(1));
      await p.send.copyPart(2);
      expect(p.clipboard.text, flow.textOf(2));
      expect(p.sendState.notice, SakoSendNotice.copied);
      await p.send.copyAll();
      expect(p.clipboard.text, flow.wholeBlock);
      await p.send.sharePart(1);
      await p.send.shareAll();
      expect(p.share.shared, [flow.textOf(1), flow.wholeBlock]);
      await p.send.copyPart(99);
      expect(p.share.shared, hasLength(2));
      p.container.read(sensitiveClipboardProvider).dispose();
    });

    test('not sent, resend and cancel', () async {
      final p = Phone(EcashHarness());
      p.send.prepare(
        FakeCashuWallet.toSakoShape(
          '${FakeCashuWallet.tokenPrefix}${'eyJpZCI6IngiLCJhbW91bnQiOjF9' * 8}',
        ),
        mode: SakoMode.parts,
      );
      await p.send.openCurrentPart();
      p.send.notSent();
      expect(p.sendState.flow!.partNumber, 1);
      expect(p.sendState.flow!.phase, SakoSendPhase.ready);
      await p.send.openCurrentPart();
      p.send.confirmSent();
      p.send.resend(1);
      expect(p.sendState.flow!.partNumber, 1);
      p.send.cancel();
      expect(p.sendState.flow!.phase, SakoSendPhase.cancelled);
      p.send.reset();
      expect(p.sendState.flow, isNull);
    });
  });

  group('receive controller', () {
    test(
      'unknown mint: shown with a warning, the service refuses the claim',
      () async {
        final ledger = FakeCashuLedger();
        final evil = FakeCashuWallet(
          mintUrl: 'https://evil.example',
          ledger: ledger,
        );
        final bob = Phone(EcashHarness(ledger: ledger));
        final quote = await evil.mintQuote(100);
        evil.simulatePayment(quote.id);
        await evil.mint(quote.id);
        final token = FakeCashuWallet.toSakoShape(await evil.sendToken(50));
        final frames = SakoEncoder().encodeToken(token).frames;
        await bob.receive.receive(frames.single, SakoInboundSource.share);
        final r = bob.receiveState;
        expect(r.candidate!.mintAllowed, isFalse);
        expect(r.candidate!.mintUrl, 'https://evil.example');
        expect(r.message, contains('Unknown mint'));
        await bob.receive.claim();
        // Not claimed; kept (encrypted) until the user adds the mint.
        expect(bob.receiveState.status, SakoClaimStatus.savedForLater);
        expect(bob.receiveState.message, contains('not in your list'));
        expect(
          bob.receiveState.pendingClaims.single.status,
          SakoPendingStatus.needsMint,
        );
        expect(await bob.h.service.balance(), 0);
      },
    );

    test('problems are surfaced; an empty clipboard is reported', () async {
      final p = Phone(EcashHarness());
      await p.receive.pasteFromClipboard();
      expect(p.receiveState.message, 'The clipboard is empty.');
      await p.receive.receive('hello', SakoInboundSource.share);
      expect(p.receiveState.message, 'No ecash found in that text.');
      final frame =
          SakoEncoder()
              .encodeToken(
                FakeCashuWallet.toSakoShape(
                  '${FakeCashuWallet.tokenPrefix}eyJpZCI6IngiLCJhbW91bnQiOjF9',
                ),
              )
              .frames
              .single;
      final bad = frame.replaceRange(10, 11, frame[10] == 'A' ? 'B' : 'A');
      await p.receive.receive(bad, SakoInboundSource.share);
      expect(p.receiveState.message, contains('damaged'));
      expect(p.receiveState.candidate, isNull);
    });

    test('two complete tokens in one paste are queued', () async {
      final ledger = FakeCashuLedger();
      final alice = EcashHarness(ledger: ledger);
      await alice.service.mintFromLightning(1000);
      final t1 = FakeCashuWallet.toSakoShape(
        await alice.service.createToken(10),
      );
      final t2 = FakeCashuWallet.toSakoShape(
        await alice.service.createToken(20),
      );
      final bob = Phone(EcashHarness(ledger: ledger));
      final text = [
        SakoEncoder().encodeToken(t1).frames.single,
        SakoEncoder().encodeToken(t2).frames.single,
      ].join('\n');
      await bob.receive.receive(text, SakoInboundSource.clipboard);
      expect(bob.receiveState.candidate!.amountSats, 10);
      expect(bob.receiveState.queued, 1);
      await bob.receive.claim();
      await bob.receive.dismiss();
      expect(bob.receiveState.candidate!.amountSats, 20);
      expect(bob.receiveState.queued, 0);
      await bob.receive.claim();
      expect(await bob.h.service.balance(), 30);
    });

    test('discard a partial transfer', () async {
      final p = Phone(EcashHarness());
      final frames =
          SakoEncoder()
              .encodeToken(
                FakeCashuWallet.toSakoShape(
                  '${FakeCashuWallet.tokenPrefix}${'eyJpZCI6IngiLCJhbW91bnQiOjF9' * 8}',
                ),
                options: const SakoOptions(mode: SakoMode.parts),
              )
              .frames;
      await p.receive.receive(frames.first, SakoInboundSource.share);
      final key = p.receiveState.pending.single.key;
      await p.receive.discardPending(key);
      expect(p.receiveState.pending, isEmpty);
    });
  });

  test('flag off: no token created, nothing read, stored or opened', () async {
    final p = Phone(EcashHarness(), enabled: false, store: ExplodingStore());
    await p.h.service.mintFromLightning(1000);
    p.clipboard.text = 'anything';

    p.send.prepare(
      FakeCashuWallet.toSakoShape(
        '${FakeCashuWallet.tokenPrefix}eyJpZCI6IngiLCJhbW91bnQiOjF9',
      ),
    );
    await p.send.createAndPrepare(100);
    await p.send.openCurrentPart();
    await p.send.copyAll();
    await p.send.shareAll();
    expect(p.sendState.flow, isNull);
    expect(p.sendState.enabled, isFalse);
    expect(await p.h.service.balance(), 1000);
    expect(p.composer.opened, isEmpty);
    expect(p.share.shared, isEmpty);
    expect(p.clipboard.text, 'anything');

    final frame =
        SakoEncoder()
            .encodeToken(
              FakeCashuWallet.toSakoShape(
                '${FakeCashuWallet.tokenPrefix}eyJpZCI6IngiLCJhbW91bnQiOjF9',
              ),
            )
            .frames
            .single;
    for (final source in SakoInboundSource.values) {
      final r = await p.receive.receive(frame, source);
      expect(r.ignored, SakoIgnoreReason.disabled);
    }
    expect(await p.receive.pasteFromClipboard(), isNull);
    await p.receive.refresh();
    await p.receive.claim();
    await p.receive.dismiss();
    await p.receive.discardPending('x/2');
    expect(p.clipboard.reads, 0);
    expect(p.receiveState.enabled, isFalse);
    expect(p.receiveState.candidate, isNull);
    expect(p.receiveState.lastResult, isNull);
  });
}
