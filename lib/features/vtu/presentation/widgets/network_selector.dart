import 'package:flutter/material.dart';

import '../../data/models/network_provider.dart';
import 'bill_widgets.dart';

/// Network selector widget for choosing mobile network
class NetworkSelector extends StatelessWidget {
  final NetworkProvider? selectedNetwork;
  final ValueChanged<NetworkProvider> onNetworkSelected;

  const NetworkSelector({
    super.key,
    this.selectedNetwork,
    required this.onNetworkSelected,
  });

  /// Short wordmark shown in the brand tile.
  static String markFor(NetworkProvider network) => switch (network) {
    NetworkProvider.mtn => 'MTN',
    NetworkProvider.glo => 'glo',
    NetworkProvider.airtel => 'airtel',
    NetworkProvider.nineMobile => '9m',
  };

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const BillLabel('Network'),
        BillTileGrid(
          children: [
            for (final network in NetworkProvider.values)
              BillProviderTile(
                label: network.label,
                mark: markFor(network),
                brandColor: Color(network.primaryColor),
                selected: selectedNetwork == network,
                onTap: () => onNetworkSelected(network),
              ),
          ],
        ),
      ],
    );
  }
}
