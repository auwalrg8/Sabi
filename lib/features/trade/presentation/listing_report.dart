import 'package:sabi_wallet/features/trade/domain/marketplace_listing.dart';

/// Where listing reports are sent.
const String reportEmail = 'sabibwallet@gmail.com';

/// Builds the `mailto:` link for reporting [listing] to Sabi support.
///
/// The body carries only public Nostr data (event id, listing id, seller
/// public key), so nothing private leaves the phone. The reporter adds the
/// reason before sending. Spaces are percent-encoded because some mail apps
/// show `+` literally.
Uri listingReportUri(MarketplaceListing listing) {
  final body = [
    'Please describe what is wrong with this listing:',
    '',
    '',
    '--- Listing details (do not edit) ---',
    'Event id: ${listing.eventId}',
    'Listing id: ${listing.d}',
    'Seller pubkey: ${listing.pubkey}',
    'Title: ${listing.title}',
  ].join('\n');
  final subject = 'Sabi Wallet listing report';
  return Uri.parse(
    'mailto:$reportEmail'
    '?subject=${Uri.encodeComponent(subject)}'
    '&body=${Uri.encodeComponent(body)}',
  );
}
