import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/nostr/presentation/widgets/nostr_onboarding_screen.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/marketplace_providers.dart';

/// What the identity is needed for (only changes the explanation).
enum IdentityPurpose { sell, chat }

/// Returns the user's identity if it can sign listings and messages.
/// Otherwise explains why one is needed and offers the existing Nostr
/// onboarding flow (create or import keys). Returns null if the user does
/// not finish it.
Future<MarketplaceIdentity?> ensureSigningIdentity(
  BuildContext context,
  WidgetRef ref, {
  IdentityPurpose purpose = IdentityPurpose.sell,
}) async {
  var identity = await ref.read(marketplaceIdentityProvider.future);
  if (identity.hasIdentity && identity.canSign) return identity;
  // The cached value may predate an identity created in Profile (or
  // elsewhere) since Trade was first opened: re-read the stored keys before
  // asking the user to set one up.
  identity = await syncNostrIdentity(ref);
  if (identity.hasIdentity && identity.canSign) return identity;
  if (!context.mounted) return null;

  final readOnly = identity.hasIdentity && !identity.canSign;
  final go = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder:
        (ctx) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(20.w, 24.h, 20.w, 16.h),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SabiToneIcon(
                  icon: Iconsax.key,
                  tone: SabiTone.purple,
                ),
                SizedBox(height: 14.h),
                Text('Set up your Nostr identity', style: AppText.h2),
                SizedBox(height: 8.h),
                Text(
                  switch ((readOnly, purpose)) {
                    (true, IdentityPurpose.sell) =>
                      'Your Nostr identity is read-only (no private key on '
                          'this phone), so it cannot sign listings. Import your '
                          'private key to sell.',
                    (true, IdentityPurpose.chat) =>
                      'Your Nostr identity is read-only (no private key on '
                          'this phone), so it cannot send or read private '
                          'messages. Import your private key to chat.',
                    (false, IdentityPurpose.sell) =>
                      'Listings are published on Nostr under your Nostr '
                          'identity. Create one in a minute, or import the one '
                          'you already use.',
                    (false, IdentityPurpose.chat) =>
                      'Private messages are sent from your Nostr identity. '
                          'Create one in a minute, or import the one you '
                          'already use.',
                  },
                  style: AppText.body,
                ),
                SizedBox(height: 20.h),
                SabiButton(
                  label: 'Set up Nostr',
                  icon: Iconsax.key,
                  onPressed: () => Navigator.pop(ctx, true),
                ),
                SizedBox(height: 10.h),
                SabiButton(
                  label: 'Not now',
                  secondary: true,
                  onPressed: () => Navigator.pop(ctx, false),
                ),
              ],
            ),
          ),
        ),
  );
  if (go != true || !context.mounted) return null;

  final done = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => const NostrOnboardingScreen(),
      fullscreenDialog: true,
    ),
  );
  if (done != true) return null;
  // The onboarding screen saves keys through the legacy NostrService; reload
  // them into NostrProfileService (same as the Profile screen does).
  identity = await syncNostrIdentity(ref);
  return identity.hasIdentity && identity.canSign ? identity : null;
}
