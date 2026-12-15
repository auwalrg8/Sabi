import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/core/services/sensitive_clipboard.dart';
import 'package:sabi_wallet/features/cashu/application/ecash_service.dart';
import 'package:sabi_wallet/features/cashu/domain/cashu_wallet.dart';
import 'package:sabi_wallet/features/sako/application/sako_receive_controller.dart';
import 'package:sabi_wallet/features/sako/data/sako_pending_claim_store.dart';
import 'package:sabi_wallet/features/sako/data/sako_transfer_store.dart';
import 'package:sabi_wallet/features/sako/domain/sako_dleq.dart';
import 'package:sabi_wallet/features/sako/domain/sako_inbound.dart';
import 'package:sabi_wallet/features/sako/domain/sako_pending_claims.dart';
import 'package:sako/sako.dart';

import 'sako_test_support.dart';

/// Only the two calls the claimer makes are scripted.
class StubEcash implements EcashService {
  TokenInfo info = const TokenInfo(
    amountSats: 21,
    mintUrl: 'https://mint.example',
    mintAllowed: true,
  );
  Object? redeemError;
  int redeemed = 0;
  int redeemCalls = 0;

  @override
  Future<TokenInfo> inspectToken(String token) async => info;

  @override
  Future<int> redeemToken(String token) async {
    redeemCalls++;
    if (redeemError != null) throw redeemError!;
    redeemed++;
    return 20;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Verdict extends SakoDleqVerifier {
  _Verdict(this.state) : super(InMemorySakoMintKeysStore());
  final SakoDleqState state;

  @override
  Future<SakoDleqResult> verifyToken(
    String token, {
    bool mintKnown = true,
  }) async => SakoDleqResult(state);
}

class _NoClipboard implements ClipboardPort {
  @override
  Future<void> setSensitive(String t) async {}
  @override
  Future<String?> getText() async => null;
  @override
  Future<void> clear() async {}
}

void main() {
  late StubEcash svc;
  late InMemorySakoPendingClaimStore store;
  late DateTime clock;
  late SakoPendingClaimer claimer;
  const token = 'cashuBsynthetic-not-a-real-token';

  SakoPendingClaimer make({SakoDleqVerifier? dleq}) => SakoPendingClaimer(
    store: store,
    ecashService: () async => svc,
    dleq: dleq,
    now: () => clock,
  );

  setUp(() {
    svc = StubEcash();
    store = InMemorySakoPendingClaimStore();
    clock = DateTime.utc(2027, 1, 5, 12);
    claimer = make();
  });

  test('add stores once per token and the list view has no token', () async {
    final a = await claimer.add(token, amountSats: 21, mintUrl: 'https://m');
    final b = await claimer.add(' $token ');
    expect(b.id, a.id);
    final list = await claimer.list();
    expect(list, hasLength(1));
    expect(list.single.amountSats, 21);
    expect(list.single.status, SakoPendingStatus.waiting);
    expect(list.single.toString(), isNot(contains('synthetic')));
  });

  test('offline: stays saved, backs off, then claims when online', () async {
    await claimer.add(token);
    svc.redeemError = const CashuException(CashuErrorCode.network, 'offline');
    var s = await claimer.runOnce();
    expect((s.attempted, s.claimed, s.stillPending), (1, 0, 1));
    var v = (await claimer.list()).single;
    expect(v.attempts, 1);
    expect(v.nextAttemptAt, clock.add(const Duration(seconds: 30)));

    // Not due yet: nothing is tried.
    s = await claimer.runOnce();
    expect(s.attempted, 0);
    expect(svc.redeemCalls, 1);

    // Due, still offline: backoff doubles.
    clock = clock.add(const Duration(seconds: 31));
    await claimer.runOnce();
    v = (await claimer.list()).single;
    expect(v.attempts, 2);
    expect(v.nextAttemptAt, clock.add(const Duration(minutes: 1)));

    // Back online: force skips the wait.
    svc.redeemError = null;
    s = await claimer.runOnce(force: true);
    expect((s.claimed, s.claimedSats, s.stillPending), (1, 20, 0));
    expect(await claimer.list(), isEmpty);
    expect(store.value, isNull, reason: 'nothing left at rest');
  });

  test('backoff doubles from 30 s and stops at one hour', () {
    expect(SakoPendingClaimer.backoff(1), const Duration(seconds: 30));
    expect(SakoPendingClaimer.backoff(2), const Duration(minutes: 1));
    expect(SakoPendingClaimer.backoff(3), const Duration(minutes: 2));
    expect(SakoPendingClaimer.backoff(20), const Duration(hours: 1));
  });

  test('already spent is dropped, not retried', () async {
    await claimer.add(token);
    svc.redeemError = const CashuException(
      CashuErrorCode.tokenAlreadySpent,
      'spent',
    );
    final s = await claimer.runOnce();
    expect(s.alreadySpent, 1);
    expect(await claimer.list(), isEmpty);
  });

  test('a mint that is not in the list is never claimed or retried', () async {
    await claimer.add(token);
    svc.info = const TokenInfo(
      amountSats: 21,
      mintUrl: 'https://other.example',
      mintAllowed: false,
    );
    await claimer.runOnce();
    expect(svc.redeemCalls, 0);
    expect((await claimer.list()).single.status, SakoPendingStatus.needsMint);
    // Once the user adds the mint, the next run claims it.
    svc.info = const TokenInfo(
      amountSats: 21,
      mintUrl: 'https://other.example',
      mintAllowed: true,
    );
    final s = await claimer.runOnce();
    expect(s.claimed, 1);
  });

  test('an invalid token is rejected and never retried', () async {
    await claimer.add(token);
    svc.redeemError = const CashuException(CashuErrorCode.invalidToken, 'bad');
    await claimer.runOnce();
    expect((await claimer.list()).single.status, SakoPendingStatus.rejected);
    final calls = svc.redeemCalls;
    await claimer.runOnce(force: true);
    expect(svc.redeemCalls, calls);
    // The user can delete it.
    await claimer.remove((await claimer.list()).single.id);
    expect(await claimer.list(), isEmpty);
  });

  test('over the beta cap: blocked, retried in an hour', () async {
    await claimer.add(token);
    svc.redeemError = const CashuException(
      CashuErrorCode.balanceCapExceeded,
      'cap',
    );
    await claimer.runOnce();
    final v = (await claimer.list()).single;
    expect(v.status, SakoPendingStatus.blocked);
    expect(v.nextAttemptAt, clock.add(const Duration(hours: 1)));
  });

  test('an offline signature check that fails blocks the claim', () async {
    claimer = make(dleq: _Verdict(SakoDleqState.invalid));
    await claimer.add(token);
    await claimer.runOnce();
    expect(svc.redeemCalls, 0);
    expect((await claimer.list()).single.status, SakoPendingStatus.rejected);
  });

  test('unverifiable (no DLEQ) still claims normally', () async {
    claimer = make(dleq: _Verdict(SakoDleqState.noDleqInToken));
    await claimer.add(token);
    final s = await claimer.runOnce();
    expect(s.claimed, 1);
  });

  test('a corrupt store reads as empty', () async {
    store.value = 'not json';
    expect(await claimer.list(), isEmpty);
    await claimer.add(token);
    expect(await claimer.list(), hasLength(1));
  });

  group('receive controller', () {
    late String text;

    SakoReceiveController controller({
      bool withPending = true,
      SakoDleqVerifier? dleq,
    }) {
      final tok = syntheticToken('testmint_shaped_1sat');
      text = 'sako://claim#${SakoEncoder().encodeToken(tok).frames.single}';
      return SakoReceiveController(
        router: SakoInboundRouter(
          store: InMemorySakoTransferStore(),
          enabled: true,
        ),
        clipboard: _NoClipboard(),
        ecashService: () async => svc,
        pendingClaims: withPending ? claimer : null,
        dleq: dleq,
      );
    }

    test('claim offline saves the token and says so', () async {
      final c = controller();
      await c.receive(text, SakoInboundSource.link);
      expect(c.state.status, SakoClaimStatus.ready);
      svc.redeemError = const CashuException(CashuErrorCode.network, 'down');
      await c.claim();
      expect(c.state.status, SakoClaimStatus.savedForLater);
      expect(c.state.pendingClaims, hasLength(1));
      expect(c.state.message, contains('claim it when you are online'));
      expect(c.state.candidate, isNull);

      // Later, online: the saved token is claimed by itself.
      svc.redeemError = null;
      final s = await c.retryPendingClaims(force: true);
      expect(s!.claimed, 1);
      expect(c.state.pendingClaims, isEmpty);
      expect(c.state.claimedSats, 20);
      expect(c.state.message, contains('Claimed 20 sats'));
    });

    test('keepForLater saves without trying the mint', () async {
      final c = controller();
      await c.receive(text, SakoInboundSource.link);
      await c.keepForLater();
      expect(svc.redeemCalls, 0);
      expect(c.state.status, SakoClaimStatus.savedForLater);
      expect(c.state.pendingClaims, hasLength(1));
      await c.discardPendingClaim(c.state.pendingClaims.single.id);
      expect(c.state.pendingClaims, isEmpty);
    });

    test('already spent is not saved', () async {
      final c = controller();
      await c.receive(text, SakoInboundSource.link);
      svc.redeemError = const CashuException(
        CashuErrorCode.tokenAlreadySpent,
        'x',
      );
      await c.claim();
      expect(c.state.status, SakoClaimStatus.failed);
      expect(await claimer.list(), isEmpty);
    });

    test(
      'without a pending store the old behaviour stays (retry by tap)',
      () async {
        final c = controller(withPending: false);
        await c.receive(text, SakoInboundSource.link);
        svc.redeemError = const CashuException(CashuErrorCode.network, 'down');
        await c.claim();
        expect(c.state.status, SakoClaimStatus.failed);
        svc.redeemError = null;
        await c.claim();
        expect(c.state.status, SakoClaimStatus.claimed);
      },
    );

    test('a failing offline signature check refuses the token', () async {
      final c = controller(dleq: _Verdict(SakoDleqState.invalid));
      await c.receive(text, SakoInboundSource.link);
      expect(c.state.status, SakoClaimStatus.failed);
      expect(c.state.message, contains('offline signature check'));
      expect(svc.redeemCalls, 0);
    });

    test('a valid verdict is shown on the candidate', () async {
      final c = controller(dleq: _Verdict(SakoDleqState.valid));
      await c.receive(text, SakoInboundSource.link);
      expect(c.state.candidate!.dleq!.state, SakoDleqState.valid);
    });
  });
}
