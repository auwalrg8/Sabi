import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/trade/domain/marketplace_listing.dart';
import 'package:sabi_wallet/features/trade/presentation/marketplace_format.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/chat_providers.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/marketplace_providers.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/category_grid.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/identity_gate.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/listing_card.dart';
import 'package:sabi_wallet/features/trade/presentation/widgets/marketplace_disclaimer.dart';
import 'package:skeletonizer/skeletonizer.dart';

import 'create_edit_listing_screen.dart';
import 'listing_detail_screen.dart';
import 'messages_view.dart';
import 'my_listings_screen.dart';
import 'saved_listings_view.dart';

/// Sections of the Trade tab (the global SabiTabBar stays unchanged; this is
/// a compact sub-navigation inside the marketplace body).
enum MarketplaceSection { browse, saved, messages, mine }

/// Asks the Trade tab to open a section (e.g. Messages after a chat
/// notification was tapped). The Trade screen resets it to null once handled.
final tradeSectionRequestProvider = StateProvider<MarketplaceSection?>(
  (ref) => null,
);

/// Trade tab: browse NIP-99 listings from the marketplace relays, saved
/// listings, selling, private messages (NIP-17) and the user's own listings.
class MarketplaceScreen extends ConsumerStatefulWidget {
  const MarketplaceScreen({super.key});

  @override
  ConsumerState<MarketplaceScreen> createState() => _MarketplaceScreenState();
}

class _MarketplaceScreenState extends ConsumerState<MarketplaceScreen> {
  final _search = TextEditingController();
  MarketplaceSection _section = MarketplaceSection.browse;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _maybeShowDisclaimer();
      _handleSectionRequest(ref.read(tradeSectionRequestProvider));
    });
  }

  void _handleSectionRequest(MarketplaceSection? section) {
    if (section == null || !mounted) return;
    ref.read(tradeSectionRequestProvider.notifier).state = null;
    _select(section);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _maybeShowDisclaimer() async {
    final prefs = ref.read(marketplacePrefsProvider);
    if (await prefs.disclaimerAccepted()) return;
    if (!mounted) return;
    if (await showMarketplaceDisclaimer(context)) {
      await prefs.acceptDisclaimer();
    }
  }

  Future<void> _openListing(MarketplaceListing listing) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ListingDetailScreen(listing: listing)),
    );
  }

  Future<void> _sell() async {
    final identity = await ensureSigningIdentity(context, ref);
    if (identity == null || !mounted) return;
    final published = await Navigator.of(context).push<MarketplaceListing>(
      MaterialPageRoute(builder: (_) => const CreateEditListingScreen()),
    );
    if (published != null) {
      ref.read(marketplaceBrowseProvider.notifier).refresh();
      ref.invalidate(myListingsProvider);
    }
  }

  Future<void> _select(MarketplaceSection section) async {
    if (section == _section) return;
    if (section == MarketplaceSection.mine ||
        section == MarketplaceSection.messages) {
      final identity = await ensureSigningIdentity(
        context,
        ref,
        purpose:
            section == MarketplaceSection.messages
                ? IdentityPurpose.chat
                : IdentityPurpose.sell,
      );
      if (identity == null || !mounted) return;
    }
    setState(() => _section = section);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<MarketplaceSection?>(
      tradeSectionRequestProvider,
      (_, next) => _handleSectionRequest(next),
    );
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(20.w, 12.h, 20.w, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Marketplace', style: AppText.h1),
                        SizedBox(height: 2.h),
                        Text(
                          'Buy and sell with people on Nostr',
                          style: AppText.label,
                        ),
                      ],
                    ),
                  ),
                  SabiHeaderButton(
                    icon: Iconsax.info_circle,
                    tooltip: 'Safety',
                    onTap: () => showMarketplaceDisclaimer(context),
                  ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(20.w, 12.h, 20.w, 8.h),
              child: MarketplaceSubNav(
                selected: _section,
                onSelect: _select,
                onSell: _sell,
                unreadMessages: ref.watch(chatUnreadCountProvider),
              ),
            ),
            Expanded(
              child: switch (_section) {
                MarketplaceSection.browse => _BrowseView(
                  search: _search,
                  onOpen: _openListing,
                ),
                MarketplaceSection.saved => const SavedListingsView(),
                MarketplaceSection.messages => const MessagesView(),
                MarketplaceSection.mine => MyListingsView(onCreate: _sell),
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Browse · Saved · (+ Sell) · Messages · My listings.
class MarketplaceSubNav extends StatelessWidget {
  const MarketplaceSubNav({
    super.key,
    required this.selected,
    required this.onSelect,
    required this.onSell,
    this.unreadMessages = 0,
  });

  final MarketplaceSection selected;
  final ValueChanged<MarketplaceSection> onSelect;
  final VoidCallback onSell;

  /// Unread message count shown on Messages (hidden at 0).
  final int unreadMessages;

  @override
  Widget build(BuildContext context) {
    Widget item(
      MarketplaceSection s,
      IconData icon,
      String label, {
      int badge = 0,
    }) {
      final active = s == selected;
      final color = active ? AppColors.primary : AppColors.textSecondary;
      return Expanded(
        child: Semantics(
          button: true,
          selected: active,
          label: badge > 0 ? '$label, $badge unread' : label,
          excludeSemantics: true,
          child: InkWell(
            key: ValueKey('subnav_${s.name}'),
            borderRadius: BorderRadius.circular(AppRadius.md),
            onTap: () {
              if (!active) HapticFeedback.selectionClick();
              onSelect(s);
            },
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 6.h),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Icon(icon, size: 20.sp, color: color),
                      if (badge > 0)
                        Positioned(
                          right: -12.w,
                          top: -6.h,
                          child: SabiCountBadge(
                            key: const ValueKey('messages_unread_badge'),
                            count: badge,
                          ),
                        ),
                    ],
                  ),
                  SizedBox(height: 3.h),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: color,
                      fontSize: 11.sp,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: EdgeInsets.symmetric(horizontal: 4.w, vertical: 2.h),
      decoration: BoxDecoration(
        color: AppColors.surfaceSoft,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        children: [
          item(MarketplaceSection.browse, Iconsax.shop, 'Browse'),
          item(MarketplaceSection.saved, Iconsax.heart, 'Saved'),
          Expanded(
            child: Semantics(
              button: true,
              label: 'Sell',
              excludeSemantics: true,
              child: InkWell(
                key: const ValueKey('subnav_sell'),
                borderRadius: BorderRadius.circular(AppRadius.md),
                onTap: onSell,
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 4.h),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 30.w,
                        height: 30.w,
                        decoration: const BoxDecoration(
                          color: AppColors.primary,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Iconsax.add,
                          size: 20.sp,
                          color: AppColors.onPrimary,
                        ),
                      ),
                      SizedBox(height: 2.h),
                      Text(
                        'Sell',
                        style: TextStyle(
                          color: AppColors.primary,
                          fontSize: 11.sp,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          item(
            MarketplaceSection.messages,
            Iconsax.messages_2,
            'Messages',
            badge: unreadMessages,
          ),
          item(MarketplaceSection.mine, Iconsax.box, 'My listings'),
        ],
      ),
    );
  }
}

class _BrowseView extends ConsumerWidget {
  const _BrowseView({required this.search, required this.onOpen});

  final TextEditingController search;
  final ValueChanged<MarketplaceListing> onOpen;

  Future<void> _editLocation(
    BuildContext context,
    MarketplaceBrowseNotifier notifier,
    String current,
  ) async {
    final value = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _LocationSheet(initial: current),
    );
    if (value != null) notifier.setLocation(value);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(marketplaceBrowseProvider);
    final notifier = ref.read(marketplaceBrowseProvider.notifier);
    final grid = ref.watch(browseGridProvider);
    final showCategories = state.category == null && state.search.isEmpty;
    final hPad = EdgeInsets.symmetric(horizontal: 20.w);

    return RefreshIndicator(
      color: AppColors.primary,
      backgroundColor: AppColors.surface,
      onRefresh: notifier.refresh,
      child: CustomScrollView(
        key: const ValueKey('marketplace_browse'),
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: hPad,
            sliver: SliverToBoxAdapter(
              child: SabiTextField(
                controller: search,
                hint: 'What are you looking for?',
                icon: Iconsax.search_normal,
                textInputAction: TextInputAction.search,
                onChanged: notifier.setSearch,
              ),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(20.w, 10.h, 20.w, 0),
            sliver: SliverToBoxAdapter(
              child: Wrap(
                spacing: 8.w,
                runSpacing: 8.h,
                children: [
                  _FilterChip(
                    key: const ValueKey('location_chip'),
                    icon: Iconsax.location,
                    label:
                        state.location.isEmpty
                            ? 'All locations'
                            : state.location,
                    active: state.location.isNotEmpty,
                    onTap:
                        () => _editLocation(context, notifier, state.location),
                    onClear:
                        state.location.isEmpty
                            ? null
                            : () => notifier.setLocation(''),
                  ),
                  if (state.category != null)
                    _FilterChip(
                      key: const ValueKey('selected_category_chip'),
                      icon: categoryIcon(state.category!),
                      label: categoryLabel(state.category!),
                      active: true,
                      onTap: () => notifier.setCategory(null),
                      onClear: () => notifier.setCategory(null),
                    ),
                ],
              ),
            ),
          ),
          if (showCategories)
            SliverPadding(
              padding: EdgeInsets.fromLTRB(20.w, 14.h, 20.w, 0),
              sliver: SliverToBoxAdapter(
                child: CategoryGrid(onSelect: notifier.setCategory),
              ),
            ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(20.w, 18.h, 12.w, 8.h),
            sliver: SliverToBoxAdapter(
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      state.category == null
                          ? 'Latest'
                          : categoryLabel(state.category!),
                      style: AppText.title,
                    ),
                  ),
                  _ViewToggle(
                    key: const ValueKey('view_grid'),
                    icon: Iconsax.element_3,
                    tooltip: 'Grid view',
                    selected: grid,
                    onTap: () => ref.read(browseGridProvider.notifier).set(true),
                  ),
                  _ViewToggle(
                    key: const ValueKey('view_list'),
                    icon: Iconsax.row_vertical,
                    tooltip: 'List view',
                    selected: !grid,
                    onTap:
                        () => ref.read(browseGridProvider.notifier).set(false),
                  ),
                ],
              ),
            ),
          ),
          ..._listingSlivers(state, grid),
        ],
      ),
    );
  }

  List<Widget> _listingSlivers(MarketplaceBrowseState state, bool grid) {
    final padding = EdgeInsets.fromLTRB(20.w, 0, 20.w, 32.h);

    // First load with nothing cached: skeleton cards.
    if (state.loading && state.listings.isEmpty) {
      return [
        SliverPadding(
          padding: padding,
          sliver: SliverToBoxAdapter(
            child: Skeletonizer(
              child: Column(
                children: [
                  for (var i = 0; i < 4; i++)
                    Padding(
                      padding: EdgeInsets.only(bottom: 10.h),
                      child: const _SkeletonCard(),
                    ),
                ],
              ),
            ),
          ),
        ),
      ];
    }

    final banner =
        state.offline || state.error != null
            ? Padding(
              padding: EdgeInsets.only(bottom: 10.h),
              child: SabiNotice(
                icon: Iconsax.wifi_square,
                tone: SabiTone.yellow,
                message:
                    state.listings.isEmpty
                        ? (state.error ??
                            'You are offline and there are no saved listings '
                                'yet. Pull down to try again.')
                        : 'Could not reach the relays. Showing saved '
                            'listings; pull down to refresh.',
              ),
            )
            : null;

    final slivers = <Widget>[
      if (banner != null)
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: 20.w),
          sliver: SliverToBoxAdapter(child: banner),
        ),
    ];

    if (state.listings.isEmpty) {
      if (!state.offline && state.error == null) {
        final filtered =
            state.category != null ||
            state.search.isNotEmpty ||
            state.location.isNotEmpty;
        slivers.add(
          SliverPadding(
            padding: padding,
            sliver: SliverToBoxAdapter(child: _EmptyState(filtered: filtered)),
          ),
        );
      }
      return slivers;
    }

    final listings = state.listings;
    if (grid) {
      slivers.add(
        SliverPadding(
          padding: padding,
          sliver: SliverGrid(
            key: const ValueKey('listings_grid'),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 10.h,
              crossAxisSpacing: 10.w,
              mainAxisExtent: 268.h,
            ),
            delegate: SliverChildBuilderDelegate(
              (_, i) => ListingGridCard(
                key: ValueKey(listings[i].dedupeKey),
                listing: listings[i],
                onTap: () => onOpen(listings[i]),
              ),
              childCount: listings.length,
            ),
          ),
        ),
      );
    } else {
      slivers.add(
        SliverPadding(
          padding: padding,
          sliver: SliverList(
            key: const ValueKey('listings_list'),
            delegate: SliverChildBuilderDelegate(
              (_, i) => Padding(
                padding: EdgeInsets.only(bottom: 10.h),
                child: ListingCard(
                  key: ValueKey(listings[i].dedupeKey),
                  listing: listings[i],
                  onTap: () => onOpen(listings[i]),
                ),
              ),
              childCount: listings.length,
            ),
          ),
        ),
      );
    }
    return slivers;
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    super.key,
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
    this.onClear,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final fg = active ? AppColors.primary : AppColors.textSecondary;
    return Material(
      color: active ? AppColors.primary.withValues(alpha: 0.12) : AppColors.surface,
      shape: StadiumBorder(
        side: BorderSide(
          color:
              active
                  ? AppColors.primary.withValues(alpha: 0.5)
                  : AppColors.lineStrong,
        ),
      ),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.fromLTRB(12.w, 7.h, onClear == null ? 12.w : 6.w, 7.h),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14.sp, color: fg),
              SizedBox(width: 6.w),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: 180.w),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: active ? AppColors.textPrimary : fg,
                    fontSize: 12.sp,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (onClear != null) ...[
                SizedBox(width: 4.w),
                InkResponse(
                  radius: 14.r,
                  onTap: onClear,
                  child: Icon(
                    Iconsax.close_circle,
                    size: 16.sp,
                    color: AppColors.textSecondary,
                    semanticLabel: 'Clear',
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ViewToggle extends StatelessWidget {
  const _ViewToggle({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      isSelected: selected,
      visualDensity: VisualDensity.compact,
      onPressed: onTap,
      icon: Icon(
        icon,
        size: 20.sp,
        color: selected ? AppColors.primary : AppColors.textMuted,
      ),
    );
  }
}

class _LocationSheet extends StatefulWidget {
  const _LocationSheet({required this.initial});

  final String initial;

  @override
  State<_LocationSheet> createState() => _LocationSheetState();
}

class _LocationSheetState extends State<_LocationSheet> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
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
            Text('Location', style: AppText.h2),
            SizedBox(height: 6.h),
            Text(
              'Show listings whose location contains this text, for example '
              'Kaduna or Lagos.',
              style: AppText.body,
            ),
            SizedBox(height: 14.h),
            SabiTextField(
              key: const ValueKey('location_input'),
              controller: _controller,
              hint: 'Town or area',
              icon: Iconsax.location,
              textInputAction: TextInputAction.done,
              inputFormatters: [LengthLimitingTextInputFormatter(80)],
              onSubmitted: (v) => Navigator.pop(context, v.trim()),
            ),
            SizedBox(height: 16.h),
            SabiButton(
              key: const ValueKey('location_apply'),
              label: 'Apply',
              onPressed: () => Navigator.pop(context, _controller.text.trim()),
            ),
            SizedBox(height: 8.h),
            SabiButton(
              label: 'All locations',
              secondary: true,
              onPressed: () => Navigator.pop(context, ''),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.filtered});

  /// A category, search or location filter is active.
  final bool filtered;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: 30.h),
      child: Column(
        children: [
          const SabiToneIcon(icon: Iconsax.shop, tone: SabiTone.neutral),
          SizedBox(height: 14.h),
          Text(
            filtered ? 'No listings found' : 'No listings yet',
            style: AppText.title,
          ),
          SizedBox(height: 6.h),
          Text(
            filtered
                ? 'Try another category, search or location, or be the first '
                    'to sell.'
                : 'Be the first to sell.',
            textAlign: TextAlign.center,
            style: AppText.body,
          ),
        ],
      ),
    );
  }
}

class _SkeletonCard extends StatelessWidget {
  const _SkeletonCard();

  @override
  Widget build(BuildContext context) {
    return SabiCard(
      padding: EdgeInsets.all(10.w),
      child: Row(
        children: [
          Bone.square(size: 84.w),
          SizedBox(width: 12.w),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('₦00,000'),
                Text('Listing title placeholder'),
                Text('Location, Nigeria'),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
