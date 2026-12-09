import 'package:intl/intl.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_payment.dart';
import 'package:sabi_wallet/features/trade/domain/marketplace_listing.dart';
import 'package:sabi_wallet/services/nostr/nostr_profile_service.dart';

/// Human labels for the fixed Sabi categories.
const Map<String, String> kCategoryLabels = {
  MarketplaceCategory.electronics: 'Electronics',
  MarketplaceCategory.fashion: 'Fashion',
  MarketplaceCategory.food: 'Food',
  MarketplaceCategory.services: 'Services',
  MarketplaceCategory.jobs: 'Jobs',
  MarketplaceCategory.housing: 'Housing',
  MarketplaceCategory.vehicles: 'Vehicles',
  MarketplaceCategory.digital: 'Digital',
  MarketplaceCategory.other: 'Other',
};

String categoryLabel(String category) =>
    kCategoryLabels[category] ??
    (category.isEmpty
        ? 'Other'
        : '${category[0].toUpperCase()}${category.substring(1)}');

/// A price as shown in the UI: the seller's currency first, the converted
/// amount second (when the rate is known).
class PriceDisplay {
  final String primary;
  final String? secondary;
  const PriceDisplay(this.primary, [this.secondary]);
}

/// Price in sats, using [btcNgn] (naira per BTC) for Naira prices.
/// Null for currencies the app cannot convert or when the rate is unknown.
int? priceInSats(ListingPrice price, double? btcNgn) {
  final direct = price.amountInSats;
  if (direct != null) return direct;
  if (price.isNaira && btcNgn != null && btcNgn > 0) {
    return (price.amount / btcNgn * 100000000).round();
  }
  return null;
}

/// Naira value of a price, or null when it cannot be converted.
double? priceInNaira(ListingPrice price, double? btcNgn) {
  if (price.isNaira) return price.amount.toDouble();
  final sats = price.amountInSats;
  if (sats == null || btcNgn == null || btcNgn <= 0) return null;
  return sats / 100000000 * btcNgn;
}

String formatNaira(num naira) =>
    '₦${sabiGroup(naira, decimals: naira < 100 && naira != naira.truncate() ? 2 : 0)}';

PriceDisplay formatListingPrice(ListingPrice price, double? btcNgn) {
  final per =
      price.frequency == null || price.frequency!.isEmpty
          ? ''
          : ' / ${price.frequency}';
  if (price.isNaira) {
    final sats = priceInSats(price, btcNgn);
    return PriceDisplay(
      '${formatNaira(price.amount)}$per',
      sats == null ? null : '≈ ${sabiSats(sats)}',
    );
  }
  final sats = price.amountInSats;
  if (sats != null) {
    final naira = priceInNaira(price, btcNgn);
    return PriceDisplay(
      '${sabiSats(sats)}$per',
      naira == null ? null : '≈ ${formatNaira(naira)}',
    );
  }
  final cur = price.currency.isEmpty ? '' : ' ${price.currency}';
  return PriceDisplay('${price.amountString}$cur$per');
}

/// `npub1abcd…wxyz`, or a shortened hex key if encoding fails.
String shortNpub(String pubkeyHex) {
  final npub = NostrProfileService.hexToNpub(pubkeyHex) ?? pubkeyHex;
  if (npub.length <= 20) return npub;
  return '${npub.substring(0, 10)}…${npub.substring(npub.length - 6)}';
}

/// "Today", "Yesterday", "3 days ago", else "12 Mar 2026".
String formatPostedDate(DateTime? date, {DateTime? now}) {
  if (date == null) return 'Unknown date';
  final n = now ?? DateTime.now();
  final today = DateTime(n.year, n.month, n.day);
  final day = DateTime(date.year, date.month, date.day);
  final diff = today.difference(day).inDays;
  if (diff <= 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  if (diff < 7) return '$diff days ago';
  return formatDay(date);
}

/// "12 Mar 2026".
String formatDay(DateTime date) => DateFormat('d MMM y').format(date);

/// Summary for the `summary` tag: first non-empty line of the description,
/// stripped of Markdown markers, at most 140 characters.
String summaryFromDescription(String description) {
  final line = description
      .split('\n')
      .map((l) => l.replaceAll(RegExp(r'^[#>\-*+\s]+'), '').trim())
      .firstWhere((l) => l.isNotEmpty, orElse: () => '');
  final plain = line.replaceAll(RegExp(r'[*_`]'), '');
  return plain.length <= 140 ? plain : '${plain.substring(0, 139)}…';
}
