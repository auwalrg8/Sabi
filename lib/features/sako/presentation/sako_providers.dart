import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sabi_wallet/config/feature_flags.dart';
import 'package:sabi_wallet/config/sako_limits.dart';
import 'package:sabi_wallet/core/services/sensitive_clipboard.dart';
import 'package:sabi_wallet/features/cashu/presentation/providers/cashu_providers.dart';
import 'package:sabi_wallet/features/sako/application/sako_receive_controller.dart';
import 'package:sabi_wallet/features/sako/application/sako_send_controller.dart';
import 'package:sabi_wallet/features/sako/application/sako_sent_controller.dart';
import 'package:sabi_wallet/features/sako/data/sako_outbound.dart';
import 'package:sabi_wallet/features/sako/data/sako_mint_keys.dart';
import 'package:sabi_wallet/features/sako/data/sako_pending_claim_store.dart';
import 'package:sabi_wallet/features/sako/data/sako_platform_inbound.dart';
import 'package:sabi_wallet/features/sako/data/sako_seen_store.dart';
import 'package:sabi_wallet/features/sako/data/sako_sent_store.dart';
import 'package:sabi_wallet/features/sako/data/sako_spend_check.dart';
import 'package:sabi_wallet/features/sako/data/sako_transfer_store.dart';
import 'package:sabi_wallet/features/sako/domain/sako_dleq.dart';
import 'package:sabi_wallet/features/sako/domain/sako_inbound.dart';
import 'package:sabi_wallet/features/sako/domain/sako_pending_claims.dart';
import 'package:sabi_wallet/features/sako/domain/sako_seen_tokens.dart';
import 'package:sabi_wallet/features/sako/domain/sako_sent_tokens.dart';
import 'package:sako/sako.dart';

/// The Sako flag ([FeatureFlags.sakoBeta]). Tests override it.
final sakoEnabledProvider = Provider<bool>((ref) => FeatureFlags.sakoBeta);

final sakoTransferStoreProvider = Provider<SakoTransferStore>(
  (ref) => const SharedPrefsSakoTransferStore(),
);

/// Tokens waiting to be claimed, encrypted in the platform keystore.
final sakoPendingClaimStoreProvider = Provider<SakoPendingClaimStore>(
  (ref) => SecureSakoPendingClaimStore(),
);

/// Cached public keys of approved mints (for the offline DLEQ check).
final sakoMintKeysStoreProvider = Provider<SakoMintKeysStore>(
  (ref) => const SharedPrefsSakoMintKeysStore(),
);

final sakoDleqVerifierProvider = Provider<SakoDleqVerifier>(
  (ref) => SakoDleqVerifier(ref.watch(sakoMintKeysStoreProvider)),
);

final sakoMintKeysRefresherProvider = Provider<SakoMintKeysRefresher>(
  (ref) => SakoMintKeysRefresher(ref.watch(sakoMintKeysStoreProvider)),
);

/// Refreshes mint keys on a schedule and for mints added during the session.
final sakoMintKeySyncProvider = Provider<SakoMintKeySync>(
  (ref) => SakoMintKeySync(ref.watch(sakoMintKeysRefresherProvider)),
);

/// Caches the keys of every mint in the user's list that is due (new mints
/// at once, the rest every few hours). Safe to call often.
final sakoMintKeysSyncRunnerProvider = Provider<Future<void> Function()>((ref) {
  return () async {
    final service = await ref.read(ecashServiceProvider.future);
    await ref
        .read(sakoMintKeySyncProvider)
        .sync(service.mintList.mints.map((m) => m.url));
  };
});

/// Fingerprints (hashes, never secrets) of ecash seen or claimed here.
final sakoSeenStoreProvider = Provider<SakoSeenStore>(
  (ref) => const SharedPrefsSakoSeenStore(),
);

final sakoSeenTokensProvider = Provider<SakoSeenTokens>(
  (ref) => SakoSeenTokens(ref.watch(sakoSeenStoreProvider)),
);

/// NUT-07 spent-state check over HTTPS (optional, user initiated).
final sakoSpendCheckProvider = Provider<SakoSpendCheck>(
  (ref) => HttpSakoSpendCheck(),
);

/// Tokens this phone sent by SMS and might still take back (encrypted).
final sakoSentStoreProvider = Provider<SakoSentStore>(
  (ref) => SecureSakoSentStore(),
);

final sakoSentLedgerProvider = Provider<SakoSentLedger>(
  (ref) => SakoSentLedger(
    store: ref.watch(sakoSentStoreProvider),
    ecashService: () => ref.read(ecashServiceProvider.future),
    spendCheck: ref.watch(sakoSpendCheckProvider),
  ),
);

/// The sender's "Sent by SMS" list.
final sakoSentControllerProvider =
    StateNotifierProvider<SakoSentController, SakoSentState>(
      (ref) => SakoSentController(
        enabled: ref.watch(sakoEnabledProvider),
        ledger: ref.watch(sakoSentLedgerProvider),
      ),
    );

final sakoPendingClaimerProvider = Provider<SakoPendingClaimer>(
  (ref) => SakoPendingClaimer(
    store: ref.watch(sakoPendingClaimStoreProvider),
    ecashService: () => ref.read(ecashServiceProvider.future),
    dleq: ref.watch(sakoDleqVerifierProvider),
    seen: ref.watch(sakoSeenTokensProvider),
  ),
);

/// The largest send in sats: the placeholder in `SakoLimits` (unset today)
/// capped by the ecash beta cap.
final sakoSendLimitProvider = FutureProvider<int?>((ref) async {
  final service = await ref.read(ecashServiceProvider.future);
  return SakoLimits.effectiveMaxSendSats(await service.capSats());
});

final sakoInboundRouterProvider = Provider<SakoInboundRouter>(
  (ref) => SakoInboundRouter(
    store: ref.watch(sakoTransferStoreProvider),
    enabled: ref.watch(sakoEnabledProvider),
  ),
);

final smsComposerProvider = Provider<SmsComposer>(
  (ref) => const UrlLauncherSmsComposer(),
);

final sakoShareSheetProvider = Provider<SakoShareSheet>(
  (ref) => const SharePlusShareSheet(),
);

/// Send by SMS. App-wide (not auto-disposed) so a transfer survives the
/// trip to the SMS app and back.
/// How Sako texts leave the phone. The default is the phone's own SMS app
/// (the person presses Send). Gateway adapters for an operator server exist in
/// packages/sako but are not offered in the app.
final sakoSmsGatewayProvider = Provider<SakoSmsGateway>(
  (ref) => sakoIntentGatewayFor(ref.watch(smsComposerProvider)),
);

final sakoSendControllerProvider =
    StateNotifierProvider<SakoSendController, SakoSendState>(
      (ref) => SakoSendController(
        enabled: ref.watch(sakoEnabledProvider),
        composer: ref.watch(smsComposerProvider),
        shareSheet: ref.watch(sakoShareSheetProvider),
        clipboard: ref.watch(sensitiveClipboardProvider),
        ecashService: () => ref.read(ecashServiceProvider.future),
        sendLimitSats: () => ref.read(sakoSendLimitProvider.future),
        sentLedger: ref.watch(sakoSentLedgerProvider),
        gateway: ref.watch(sakoSmsGatewayProvider),
      ),
    );

/// Receive by SMS. App-wide: links and shares arrive at any time.
final sakoReceiveControllerProvider =
    StateNotifierProvider<SakoReceiveController, SakoReceiveState>(
      (ref) => SakoReceiveController(
        router: ref.watch(sakoInboundRouterProvider),
        clipboard: ref.watch(clipboardPortProvider),
        ecashService: () => ref.read(ecashServiceProvider.future),
        pendingClaims: ref.watch(sakoPendingClaimerProvider),
        dleq: ref.watch(sakoDleqVerifierProvider),
        seen: ref.watch(sakoSeenTokensProvider),
        spendCheck: ref.watch(sakoSpendCheckProvider),
        ensureMintKeys: ref.watch(sakoMintKeySyncProvider).refreshNow,
      ),
    );

final sakoPlatformInboundProvider = Provider<SakoPlatformInbound>(
  (ref) => SakoPlatformInbound(),
);

/// Read once when the app starts (`SabiWalletApp`).
///
/// Flag on: enables the Android share/link entry point and forwards every
/// link or share to [sakoReceiveControllerProvider] (which never claims
/// without a tap).
///
/// Flag off: reads, stores and claims nothing. The only call is resetting
/// the Android entry point to its manifest default (disabled), so a device
/// that once ran a flag-on build stops offering Sabi as a share target.
final sakoInboundBootstrapProvider = Provider<void>((ref) {
  final platform = ref.watch(sakoPlatformInboundProvider);
  if (!ref.watch(sakoEnabledProvider)) {
    unawaited(platform.setEnabled(false));
    return;
  }
  unawaited(platform.setEnabled(true));
  unawaited(
    platform.listen((t) async {
      await ref
          .read(sakoReceiveControllerProvider.notifier)
          .receive(t.text, t.source);
    }),
  );
  ref.onDispose(platform.stop);

  // Pending until online: refresh the cached mint keys and claim saved
  // tokens at start, every minute, and whenever the app comes back to the
  // front. No connectivity plugin: a claim that cannot reach the mint just
  // backs off (30 s, 1 min, 2 min ... at most 1 h).
  final syncKeys = ref.read(sakoMintKeysSyncRunnerProvider);
  Future<void> tick({bool force = false}) async {
    try {
      final controller = ref.read(sakoReceiveControllerProvider.notifier);
      // Mints added during the session are picked up on the next tick (and
      // when the Receive screen opens), not only at app start.
      await syncKeys();
      await controller.retryPendingClaims(force: force);
    } catch (_) {
      // Offline or not ready: try again on the next tick.
    }
  }

  unawaited(ref.read(sakoReceiveControllerProvider.notifier).refresh());
  unawaited(tick());
  final timer = Timer.periodic(const Duration(minutes: 1), (_) => tick());
  final lifecycle = AppLifecycleListener(
    onResume: () => unawaited(tick(force: true)),
  );
  ref.onDispose(() {
    timer.cancel();
    lifecycle.dispose();
  });
});
