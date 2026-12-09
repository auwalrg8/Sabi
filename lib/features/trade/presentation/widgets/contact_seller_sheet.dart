import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/trade/data/marketplace_service.dart';
import 'package:sabi_wallet/features/trade/domain/marketplace_listing.dart';
import 'package:sabi_wallet/features/trade/domain/naddr.dart';
import 'package:sabi_wallet/services/nostr/nostr_profile_service.dart';
import 'package:share_plus/share_plus.dart';

/// `nostr:naddr1…` reference to the active version of [listing], with two
/// marketplace relays as hints. Falls back to the raw `a` address.
String listingReference(MarketplaceListing listing) {
  final naddr = Naddr.encode(
    identifier: listing.d,
    pubkeyHex: listing.pubkey,
    kind: ListingKind.active,
    relays: kMarketplaceRelays.take(2).toList(),
  );
  return naddr != null ? 'nostr:$naddr' : listing.activeAddress;
}

/// Prefilled first message to a seller. [note] is the buyer's own text
/// (e.g. from a quick-reply chip); without it a default question is used.
String contactMessage(MarketplaceListing listing, {String? note}) {
  final text = note?.trim() ?? '';
  if (text.isEmpty) {
    return 'Hi! I saw your listing "${listing.title}" on Sabi Wallet. '
        'Is it still available?\n\n${listingReference(listing)}';
  }
  return '$text\n\nAbout your listing "${listing.title}" on Sabi Wallet:\n'
      '${listingReference(listing)}';
}

/// Contact seller sheet.
///
/// Sabi has no working in-app DM screen yet, so this hands the user a
/// prefilled message and the seller's npub to use in any Nostr app.
/// It deliberately does not use the old NIP-04 code in the legacy
/// NostrService (deprecated, leaks metadata).
// TODO(#71): replace with an in-app NIP-17 private DM thread (NIP-44
// encryption + NIP-59 gift wrap) prefilled with the listing's `a` tag.
Future<void> showContactSellerSheet(
  BuildContext context,
  MarketplaceListing listing, {
  String? note,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => ContactSellerSheet(listing: listing, note: note),
  );
}

class ContactSellerSheet extends StatelessWidget {
  const ContactSellerSheet({super.key, required this.listing, this.note});

  final MarketplaceListing listing;

  /// Buyer's message typed in the listing's chat box (optional).
  final String? note;

  @override
  Widget build(BuildContext context) {
    final message = contactMessage(listing, note: note);
    final npub = NostrProfileService.hexToNpub(listing.pubkey) ?? listing.pubkey;

    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20.w,
          24.h,
          20.w,
          16.h + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Contact seller', style: AppText.h2),
            SizedBox(height: 8.h),
            Text(
              'In-app chat is coming. For now, copy this message and send it '
              'to the seller from a Nostr app (for example Primal, Damus or '
              'Amethyst) using their npub.',
              style: AppText.body,
            ),
            SizedBox(height: 16.h),
            SabiCard(
              padding: EdgeInsets.all(14.w),
              child: SelectableText(
                message,
                key: const ValueKey('contact_message'),
                style: AppText.label,
              ),
            ),
            SizedBox(height: 16.h),
            SabiButton(
              label: 'Copy message',
              icon: Iconsax.copy,
              onPressed: () => sabiCopy(context, message, 'Message'),
            ),
            SizedBox(height: 10.h),
            SabiButton(
              label: 'Copy seller npub',
              icon: Iconsax.user,
              secondary: true,
              onPressed: () => sabiCopy(context, npub, 'Seller npub'),
            ),
            SizedBox(height: 10.h),
            // url_launcher is not a dependency, so there is no direct
            // "open nostr: link" button; the system share sheet lets the
            // user pick their Nostr app instead.
            SabiButton(
              label: 'Share to another app',
              icon: Iconsax.share,
              secondary: true,
              onPressed:
                  () => SharePlus.instance.share(ShareParams(text: message)),
            ),
            SizedBox(height: 12.h),
            const SabiNotice(
              icon: Iconsax.shield_tick,
              tone: SabiTone.yellow,
              message:
                  'Never share your seed phrase, PIN or private key (nsec) '
                  'in a chat, with anyone.',
            ),
          ],
        ),
      ),
    );
  }
}
