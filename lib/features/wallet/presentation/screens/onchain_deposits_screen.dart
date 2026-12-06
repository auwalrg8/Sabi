import 'package:flutter/material.dart';

import 'unclaimed_deposits_screen.dart';

/// Kept for its existing entry points (balance card, receive screen).
///
/// This used to be a second deposits list fed by a parser that read a
/// `confirmations` field the SDK's DepositInfo never had, so it always
/// showed "Confirmations: 0" with the Claim button disabled. It now shows
/// the single Pending Deposits screen, which prices claims with the SDK.
class OnchainDepositsScreen extends StatelessWidget {
  const OnchainDepositsScreen({super.key});

  @override
  Widget build(BuildContext context) => const UnclaimedDepositsScreen();
}
