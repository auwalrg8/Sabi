import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/trade/presentation/marketplace_format.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/marketplace_providers.dart';

/// Display name from the kind 0 profile, else the short npub.
String peerName(WidgetRef ref, String pubkey) =>
    ref.watch(sellerProfileProvider(pubkey)).valueOrNull?.displayNameOrFallback ??
    shortNpub(pubkey);

/// Round avatar from the peer's kind 0 `picture`, falling back to an
/// initial.
class PeerAvatar extends ConsumerWidget {
  const PeerAvatar({super.key, required this.pubkey, required this.size});

  final String pubkey;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(sellerProfileProvider(pubkey)).valueOrNull;
    final name = profile?.displayNameOrFallback ?? shortNpub(pubkey);
    final picture = profile?.picture;
    final fallback = SabiInitialAvatar(name: name, size: size);
    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child:
            picture == null || picture.isEmpty
                ? fallback
                : CachedNetworkImage(
                  imageUrl: picture,
                  fit: BoxFit.cover,
                  placeholder: (_, __) => fallback,
                  errorWidget: (_, __, ___) => fallback,
                ),
      ),
    );
  }
}
