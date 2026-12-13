import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/core/services/secure_storage_service.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_pin_sheet.dart';
import 'package:sabi_wallet/features/trade/domain/marketplace_listing.dart';
import 'package:sabi_wallet/features/trade/presentation/marketplace_format.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/marketplace_providers.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/balance_provider.dart';
import 'package:sabi_wallet/features/wallet/presentation/providers/rate_provider.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:sabi_wallet/services/nostr/models/models.dart';
import 'package:sabi_wallet/services/nostr/zap_service.dart';

import 'contact_seller_sheet.dart';

enum ListingPaymentStatus { sent, pending, failed }

class ListingPaymentOutcome {
  final ListingPaymentStatus status;
  final String? message;
  const ListingPaymentOutcome(this.status, [this.message]);
}

/// Pays a seller's Lightning address with a NIP-57 zap.
typedef ListingPayer =
    Future<ListingPaymentOutcome> Function({
      required String sellerPubkey,
      required int amountSats,
      String? comment,
      String? eventId,
      String? sellerName,
    });

/// Default payer: [ZapService.sendZap] (LNURL-pay to the seller's lud16 /
/// lud06 with a zap request), paying the invoice with the Breez wallet.
final listingPayerProvider = Provider<ListingPayer>((ref) => _zapSeller);

Future<ListingPaymentOutcome> _zapSeller({
  required String sellerPubkey,
  required int amountSats,
  String? comment,
  String? eventId,
  String? sellerName,
}) async {
  var pending = false;
  Object? payError;
  final result = await ZapService().sendZap(
    recipientPubkey: sellerPubkey,
    amountSats: amountSats,
    comment: comment,
    eventId: eventId,
    getBalance: BreezSparkService.getBalance,
    payInvoice: (bolt11) async {
      try {
        final r = await BreezSparkService.sendPayment(
          bolt11,
          sats: amountSats,
          comment: comment ?? '',
          recipientName: sellerName,
        );
        final payment = r['payment'];
        return (payment as dynamic)?.id as String? ?? 'sent';
      } on PaymentPendingException {
        pending = true;
        rethrow;
      } catch (e) {
        payError = e;
        rethrow;
      }
    },
  );
  if (result.isSuccess) return const ListingPaymentOutcome(ListingPaymentStatus.sent);
  if (pending) {
    return const ListingPaymentOutcome(
      ListingPaymentStatus.pending,
      BreezSparkService.paymentMayStillBeProcessingMessage,
    );
  }
  return ListingPaymentOutcome(
    ListingPaymentStatus.failed,
    payError != null
        ? BreezSparkService.getUserFriendlyErrorMessage(payError)
        : result.error,
  );
}

Future<void> showPaySellerSheet(
  BuildContext context,
  MarketplaceListing listing,
) async {
  final next = await showSabiBottomSheet<String>(
    context: context,
    scrollable: true,
    builder: (_) => PaySellerSheet(listing: listing),
  );
  if (next == 'contact' && context.mounted) {
    await showContactSellerSheet(context, listing);
  }
}

enum _Step { form, confirm, sending, done }

/// Pay / Zap flow: amount (defaults to the listing price in sats), optional
/// note, review, app PIN, then the zap. Payments are final; nothing here
/// suggests otherwise.
class PaySellerSheet extends ConsumerStatefulWidget {
  const PaySellerSheet({super.key, required this.listing});

  final MarketplaceListing listing;

  @override
  ConsumerState<PaySellerSheet> createState() => _PaySellerSheetState();
}

class _PaySellerSheetState extends ConsumerState<PaySellerSheet> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  _Step _step = _Step.form;
  String? _error;
  bool _prefilled = false;
  ListingPaymentOutcome? _outcome;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  int get _sats => int.tryParse(_amount.text.replaceAll(',', '').trim()) ?? 0;

  void _review() {
    if (_sats <= 0) {
      setState(() => _error = 'Enter an amount in sats');
      return;
    }
    setState(() {
      _error = null;
      _step = _Step.confirm;
    });
  }

  Future<void> _pay(NostrProfile profile) async {
    final ok = await sabiConfirmPin(
      context,
      ref.read(secureStorageServiceProvider),
      message: 'Enter your app PIN to pay this seller.',
    );
    if (!ok || !mounted) return;
    setState(() => _step = _Step.sending);
    ListingPaymentOutcome outcome;
    try {
      outcome = await ref.read(listingPayerProvider)(
        sellerPubkey: widget.listing.pubkey,
        amountSats: _sats,
        comment: _note.text.trim().isEmpty ? null : _note.text.trim(),
        eventId:
            widget.listing.eventId.isEmpty ? null : widget.listing.eventId,
        sellerName: profile.displayNameOrFallback,
      );
    } catch (e) {
      LoggerService.warn('Marketplace payment error: $e');
      outcome = ListingPaymentOutcome(ListingPaymentStatus.failed, '$e');
    }
    if (!mounted) return;
    if (outcome.status != ListingPaymentStatus.failed) {
      ref.read(balanceNotifierProvider.notifier).refresh();
    }
    HapticFeedback.mediumImpact();
    setState(() {
      _outcome = outcome;
      _step = _Step.done;
    });
  }

  @override
  Widget build(BuildContext context) {
    final profileAsync = ref.watch(sellerProfileProvider(widget.listing.pubkey));
    final rate = ref.watch(btcToNgnRateProvider).valueOrNull;

    Widget body;
    if (profileAsync.isLoading) {
      body = Padding(
        padding: EdgeInsets.symmetric(vertical: 40.h),
        child: const Center(
          child: CircularProgressIndicator(color: AppColors.textPrimary),
        ),
      );
    } else {
      final profile = profileAsync.valueOrNull;
      if (profile == null || !profile.canReceiveZaps) {
        body = _NoLightningAddress(listing: widget.listing);
      } else {
        if (!_prefilled) {
          _prefilled = true;
          final suggested = priceInSats(widget.listing.price, rate);
          if (suggested != null && suggested > 0) {
            _amount.text = '$suggested';
          }
        }
        body = switch (_step) {
          _Step.form => _form(profile, rate),
          _Step.confirm => _confirm(profile, rate),
          _Step.sending => _sending(),
          _Step.done => _result(),
        };
      }
    }

    // The Sabi sheet adds the handle, padding, scrolling and keyboard inset.
    return PopScope(canPop: _step != _Step.sending, child: body);
  }

  String? _nairaHint(double? rate) {
    if (rate == null || _sats <= 0) return null;
    return '≈ ${formatNaira(_sats / 100000000 * rate)}';
  }

  Widget _form(NostrProfile profile, double? rate) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Pay with Lightning', style: AppText.h2),
        SizedBox(height: 6.h),
        Text(
          'Sends a zap to ${profile.displayNameOrFallback} '
          '(${profile.lightningAddress}). Agree the price with the seller first.',
          style: AppText.body,
        ),
        SizedBox(height: 18.h),
        Text('Amount (sats)', style: AppText.label),
        SizedBox(height: 6.h),
        SabiTextField(
          controller: _amount,
          hint: '0',
          large: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          suffixText: 'sats',
          error: _error != null,
          onChanged: (_) => setState(() => _error = null),
        ),
        if (_nairaHint(rate) != null) ...[
          SizedBox(height: 6.h),
          Text(_nairaHint(rate)!, style: AppText.caption),
        ],
        if (_error != null) ...[
          SizedBox(height: 6.h),
          Text(
            _error!,
            style: AppText.caption.copyWith(color: AppColors.statusDanger),
          ),
        ],
        SizedBox(height: 14.h),
        Text('Note (optional, public in the zap)', style: AppText.label),
        SizedBox(height: 6.h),
        SabiTextField(
          controller: _note,
          hint: 'e.g. For the blue phone',
          inputFormatters: [LengthLimitingTextInputFormatter(140)],
        ),
        SizedBox(height: 20.h),
        SabiPrimaryButton(label: 'Review payment', onPressed: _review),
      ],
    );
  }

  Widget _confirm(NostrProfile profile, double? rate) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Confirm payment', style: AppText.h2),
        SizedBox(height: 16.h),
        SabiAmountHero(
          label: 'You pay',
          amount: sabiGroup(_sats),
          suffix: 'sats',
          secondary: _nairaHint(rate),
        ),
        SizedBox(height: 14.h),
        SabiDetailsCard(
          rows: [
            SabiDetail('To', profile.displayNameOrFallback),
            SabiDetail('Lightning address', profile.lightningAddress ?? ''),
            SabiDetail('For', widget.listing.title),
            if (_note.text.trim().isNotEmpty)
              SabiDetail('Note', _note.text.trim()),
          ],
        ),
        SizedBox(height: 14.h),
        const SabiNotice(
          icon: Iconsax.warning_2,
          tone: SabiTone.yellow,
          message:
              'Lightning payments are final. Sabi cannot reverse or refund '
              'this payment if the seller does not deliver.',
        ),
        SizedBox(height: 18.h),
        SabiButton(
          label: 'Pay ${sabiSats(_sats)}',
          icon: Iconsax.flash_1,
          onPressed: () => _pay(profile),
        ),
        SizedBox(height: 10.h),
        SabiButton(
          label: 'Back',
          secondary: true,
          onPressed: () => setState(() => _step = _Step.form),
        ),
      ],
    );
  }

  Widget _sending() {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 40.h),
      child: Column(
        children: [
          const CircularProgressIndicator(color: AppColors.textPrimary),
          SizedBox(height: 16.h),
          Text('Sending payment…', style: AppText.body),
        ],
      ),
    );
  }

  Widget _result() {
    final o = _outcome!;
    final (icon, tone, title, message) = switch (o.status) {
      ListingPaymentStatus.sent => (
        Iconsax.tick_circle,
        SabiTone.green,
        'Payment sent',
        '${sabiSats(_sats)} sent to the seller. It shows in your Activity.',
      ),
      ListingPaymentStatus.pending => (
        Iconsax.clock,
        SabiTone.yellow,
        'Payment processing',
        o.message ?? BreezSparkService.paymentMayStillBeProcessingMessage,
      ),
      ListingPaymentStatus.failed => (
        Iconsax.close_circle,
        SabiTone.red,
        'Payment failed',
        o.message ?? 'The payment did not go through.',
      ),
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SabiResultBadge(icon: icon, tone: tone, animate: false),
        SizedBox(height: 14.h),
        Text(title, style: AppText.h2),
        SizedBox(height: 8.h),
        Text(message, style: AppText.body, textAlign: TextAlign.center),
        SizedBox(height: 20.h),
        if (o.status == ListingPaymentStatus.failed) ...[
          SabiButton(
            label: 'Try again',
            onPressed: () => setState(() => _step = _Step.confirm),
          ),
          SizedBox(height: 10.h),
        ],
        SabiButton(
          label: 'Done',
          secondary: o.status == ListingPaymentStatus.failed,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

/// Friendly dead end when the seller can't receive zaps: explains what to
/// do instead and offers to message them. Never shown as an error.
class _NoLightningAddress extends StatelessWidget {
  const _NoLightningAddress({required this.listing});

  final MarketplaceListing listing;

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const ValueKey('no_lightning_address'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: SabiToneIcon(
            icon: Iconsax.flash_1,
            tone: SabiTone.orange,
            size: 48.w,
          ),
        ),
        SizedBox(height: 14.h),
        Text('This seller can\'t receive zaps yet', style: AppText.h2),
        SizedBox(height: 8.h),
        Text(
          'There\'s no Lightning address on their Nostr profile, so Sabi '
          'can\'t pay them directly. Message them and ask for a Lightning '
          'invoice, then pay it from Send.',
          style: AppText.body,
        ),
        SizedBox(height: 20.h),
        SabiPrimaryButton(
          key: const ValueKey('no_ln_contact'),
          label: 'Contact seller',
          icon: Iconsax.message,
          onPressed: () => Navigator.of(context).pop('contact'),
        ),
        SizedBox(height: 10.h),
        SabiSecondaryButton(
          label: 'Not now',
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}
