import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/trade/data/marketplace_service.dart';
import 'package:sabi_wallet/features/trade/domain/marketplace_listing.dart';
import 'package:sabi_wallet/features/trade/domain/naddr.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/contact_providers.dart';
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

/// Text prefilled in WhatsApp when contacting a seller who published a
/// phone number.
String whatsAppListingMessage(MarketplaceListing listing) =>
    'Hi, I\'m interested in your listing "${listing.title}" on Sabi Wallet: '
    '${listingReference(listing)}';

/// "Share / copy" sheet, the secondary option next to in-app chat: hands the
/// user a prefilled message and the seller's npub to use in another Nostr
/// app or to share. It deliberately does not use the old NIP-04 code in the
/// legacy NostrService (deprecated, leaks metadata).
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

class ContactSellerSheet extends ConsumerWidget {
  const ContactSellerSheet({super.key, required this.listing, this.note});

  final MarketplaceListing listing;

  /// Buyer's message typed in the listing's chat box (optional).
  final String? note;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final message = contactMessage(listing, note: note);
    final reference = listingReference(listing);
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
            Text('Share or copy', style: AppText.h2),
            SizedBox(height: 8.h),
            Text(
              'Prefer another Nostr app? Copy this message and send it to '
              'the seller using their npub, or share the listing.',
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
            SabiButton(
              key: const ValueKey('open_nostr_app'),
              label: 'Open in Nostr app',
              icon: Iconsax.export_3,
              secondary: true,
              // Only a proper `nostr:naddr1…` link; the raw `a` fallback is
              // not a URI another app can open.
              onPressed:
                  reference.startsWith('nostr:')
                      ? () => openExternal(
                        context,
                        ref,
                        Uri.tryParse(reference),
                        failure: 'No Nostr app found on this phone',
                      )
                      : null,
            ),
            SizedBox(height: 10.h),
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
