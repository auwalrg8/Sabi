import 'package:sabi_wallet/services/breez_spark_service.dart';

/// The main (Breez Spark) Lightning wallet, as the ecash beta needs it:
/// pay a mint's invoice, check what it can spend, and create an invoice to
/// withdraw ecash into.
abstract class LightningPayer {
  /// Sats the main wallet can spend right now.
  Future<int> availableSats();

  /// Pays [bolt11]. Throws if the payment fails; throws
  /// [PaymentPendingException] if the outcome is not known yet.
  Future<void> payInvoice(String bolt11);

  /// A BOLT11 invoice for [amountSats] into the main wallet.
  Future<String> createInvoice(int amountSats, {String memo = ''});
}

class BreezLightningPayer implements LightningPayer {
  const BreezLightningPayer();

  @override
  Future<int> availableSats() => BreezSparkService.getBalance();

  @override
  Future<void> payInvoice(String bolt11) async {
    // Amount comes from the invoice; sendPayment handles pending/timeout.
    await BreezSparkService.sendPayment(bolt11, recipientName: 'Ecash mint');
  }

  @override
  Future<String> createInvoice(int amountSats, {String memo = ''}) =>
      BreezSparkService.createInvoice(sats: amountSats, memo: memo);
}
