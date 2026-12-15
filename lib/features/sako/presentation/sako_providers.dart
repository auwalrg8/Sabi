import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sabi_wallet/config/feature_flags.dart';
import 'package:sabi_wallet/core/services/sensitive_clipboard.dart';
import 'package:sabi_wallet/features/cashu/presentation/providers/cashu_providers.dart';
import 'package:sabi_wallet/features/sako/application/sako_receive_controller.dart';
import 'package:sabi_wallet/features/sako/application/sako_send_controller.dart';
import 'package:sabi_wallet/features/sako/data/sako_outbound.dart';
import 'package:sabi_wallet/features/sako/data/sako_transfer_store.dart';
import 'package:sabi_wallet/features/sako/domain/sako_inbound.dart';

/// The Sako flag ([FeatureFlags.sakoBeta]). Tests override it.
final sakoEnabledProvider = Provider<bool>((ref) => FeatureFlags.sakoBeta);

final sakoTransferStoreProvider = Provider<SakoTransferStore>(
  (ref) => const SharedPrefsSakoTransferStore(),
);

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
final sakoSendControllerProvider =
    StateNotifierProvider<SakoSendController, SakoSendState>(
      (ref) => SakoSendController(
        enabled: ref.watch(sakoEnabledProvider),
        composer: ref.watch(smsComposerProvider),
        shareSheet: ref.watch(sakoShareSheetProvider),
        clipboard: ref.watch(sensitiveClipboardProvider),
        ecashService: () => ref.read(ecashServiceProvider.future),
      ),
    );

/// Receive by SMS. App-wide: links and shares arrive at any time.
final sakoReceiveControllerProvider =
    StateNotifierProvider<SakoReceiveController, SakoReceiveState>(
      (ref) => SakoReceiveController(
        router: ref.watch(sakoInboundRouterProvider),
        clipboard: ref.watch(clipboardPortProvider),
        ecashService: () => ref.read(ecashServiceProvider.future),
      ),
    );
