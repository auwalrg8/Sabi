import 'package:flutter/material.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/wallet/domain/onchain_rules.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens a Bitcoin transaction on mempool.space, where the user can see its
/// confirmations. Renders nothing for an id that is not a Bitcoin txid.
class MempoolLinkButton extends StatelessWidget {
  const MempoolLinkButton({super.key, required this.txid, this.onOpen});

  final String? txid;

  /// Test hook; defaults to opening the page in the browser.
  final void Function(Uri uri)? onOpen;

  static void _open(Uri uri) =>
      launchUrl(uri, mode: LaunchMode.externalApplication);

  @override
  Widget build(BuildContext context) {
    final id = txid;
    if (!isBitcoinTxid(id)) return const SizedBox.shrink();
    return SabiSecondaryButton(
      label: AppLocalizations.of(context)!.viewOnMempool,
      icon: Icons.open_in_new_rounded,
      onPressed: () => (onOpen ?? _open)(mempoolTxUri(id!)),
    );
  }
}
