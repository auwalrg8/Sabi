import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';

import '../../data/models/models.dart';
import '../../services/vtu_service.dart';
import '../screens/vtu_order_history_screen.dart';

/// Shared building blocks for the bills (airtime, data, electricity, cable)
/// screens.

/// "₦1,500" or "₦1,499.50".
String billNaira(double amount) =>
    '₦${sabiGroup(amount, decimals: amount % 1 == 0 ? 0 : 2)}';

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// "6 Dec 2026, 14:05".
String billDate(DateTime date) {
  final d = date.toLocal();
  final hh = d.hour.toString().padLeft(2, '0');
  final mm = d.minute.toString().padLeft(2, '0');
  return '${d.day} ${_months[d.month - 1]} ${d.year}, $hh:$mm';
}

/// "Just now", "5m ago", "3h ago", "2d ago", then "6 Dec".
String billRelativeDate(DateTime date, {DateTime? now}) {
  final d = date.toLocal();
  final diff = (now ?? DateTime.now()).difference(d);
  if (diff.inMinutes < 1) return 'Just now';
  if (diff.inHours < 1) return '${diff.inMinutes}m ago';
  if (diff.inDays < 1) return '${diff.inHours}h ago';
  if (diff.inDays < 7) return '${diff.inDays}d ago';
  return '${d.day} ${_months[d.month - 1]}';
}

/// Groups a prepaid token in fours: "1234 5678 9012 3456 7890".
String billFormatToken(String token) {
  final compact = token.replaceAll(RegExp(r'\s|-'), '');
  if (!RegExp(r'^\d{12,}$').hasMatch(compact)) return token;
  return compact.replaceAllMapped(RegExp(r'.{1,4}'), (m) => '${m[0]} ').trim();
}

/// True when an electricity order's [VtuOrder.token] is a real prepaid token
/// (20 digits). The service falls back to the transaction id when the
/// provider returns no token, which must not be presented as one.
bool billHasMeterToken(VtuOrder order) {
  if (order.serviceType != VtuServiceType.electricity) return false;
  final compact = (order.token ?? '').replaceAll(RegExp(r'\s|-'), '');
  return RegExp(r'^\d{20}$').hasMatch(compact);
}

IconData billServiceIcon(VtuServiceType type) => switch (type) {
  VtuServiceType.airtime => Iconsax.call,
  VtuServiceType.data => Iconsax.wifi,
  VtuServiceType.electricity => Iconsax.flash_1,
  VtuServiceType.cableTv => Iconsax.monitor,
};

SabiTone billServiceTone(VtuServiceType type) => switch (type) {
  VtuServiceType.airtime => SabiTone.orange,
  VtuServiceType.data => SabiTone.purple,
  VtuServiceType.electricity => SabiTone.yellow,
  VtuServiceType.cableTv => SabiTone.green,
};

SabiTone billStatusTone(VtuOrderStatus status) => switch (status) {
  VtuOrderStatus.completed => SabiTone.green,
  VtuOrderStatus.failed => SabiTone.red,
  VtuOrderStatus.refunded => SabiTone.purple,
  VtuOrderStatus.pending || VtuOrderStatus.processing => SabiTone.yellow,
};

/// Page frame: top bar with an order-history shortcut, scrolling body and an
/// optional pinned bottom action.
class BillScaffold extends StatelessWidget {
  const BillScaffold({
    super.key,
    required this.title,
    required this.children,
    this.bottom,
    this.showHistory = true,
    this.trailing,
  });

  final String title;
  final List<Widget> children;
  final Widget? bottom;
  final bool showHistory;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            SabiTopBar(
              title: title,
              trailing:
                  trailing ??
                  (showHistory
                      ? SabiHeaderButton(
                        icon: Iconsax.receipt_1,
                        tooltip: 'Order history',
                        onTap:
                            () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const VtuOrderHistoryScreen(),
                              ),
                            ),
                      )
                      : null),
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(20.w, 8.h, 20.w, 24.h),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                children: children,
              ),
            ),
            if (bottom != null) BillBottomBar(child: bottom!),
          ],
        ),
      ),
    );
  }
}

/// Pinned area for the primary action.
class BillBottomBar extends StatelessWidget {
  const BillBottomBar({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.fromLTRB(20.w, 12.h, 20.w, 16.h),
      decoration: const BoxDecoration(
        color: AppColors.background,
        border: Border(top: BorderSide(color: AppColors.line)),
      ),
      child: child,
    );
  }
}

/// Section label with an optional trailing widget (e.g. a "Contacts" link).
class BillLabel extends StatelessWidget {
  const BillLabel(this.text, {super.key, this.trailing, this.bottomGap});

  final String text;
  final Widget? trailing;
  final double? bottomGap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: bottomGap ?? 10.h),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: AppText.label.copyWith(color: AppColors.textPrimary),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// Small orange text action ("Contacts", "Verify").
class BillLinkButton extends StatelessWidget {
  const BillLinkButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
  });

  final String label;
  final VoidCallback? onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final color = onTap == null ? AppColors.textMuted : AppColors.primary;
    return InkWell(
      onTap:
          onTap == null
              ? null
              : () {
                HapticFeedback.selectionClick();
                onTap!();
              },
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 6.w, vertical: 4.h),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, color: color, size: 16.sp),
              SizedBox(width: 5.w),
            ],
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 13.sp,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Red helper text under a field.
class BillFieldError extends StatelessWidget {
  const BillFieldError(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: 8.h, left: 4.w),
      child: Text(
        text,
        style: TextStyle(color: AppColors.accentRed, fontSize: 12.sp),
      ),
    );
  }
}

/// Muted helper text under a field.
class BillFieldHint extends StatelessWidget {
  const BillFieldHint(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: 8.h, left: 4.w),
      child: Text(text, style: AppText.caption),
    );
  }
}

/// Rounded square in a provider's brand colour with its initials, standing in
/// for a logo.
class BillBrandMark extends StatelessWidget {
  const BillBrandMark({
    super.key,
    required this.label,
    required this.color,
    this.size,
    this.icon,
  });

  final String label;
  final Color color;
  final double? size;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final s = size ?? 40.w;
    final onColor =
        color.computeLuminance() > 0.45
            ? const Color(0xFF14110A)
            : Colors.white;
    return Container(
      width: s,
      height: s,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(s * 0.3),
      ),
      child:
          icon != null
              ? Icon(icon, color: onColor, size: s * 0.5)
              : FittedBox(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: s * 0.12),
                  child: Text(
                    label,
                    style: TextStyle(
                      color: onColor,
                      fontSize: s * 0.32,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.2,
                    ),
                  ),
                ),
              ),
    );
  }
}

/// Selectable provider tile (network, disco, cable company).
class BillProviderTile extends StatelessWidget {
  const BillProviderTile({
    super.key,
    required this.label,
    required this.mark,
    required this.brandColor,
    required this.selected,
    required this.onTap,
    this.markIcon,
  });

  final String label;
  final String mark;
  final Color brandColor;
  final bool selected;
  final VoidCallback onTap;
  final IconData? markIcon;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: EdgeInsets.symmetric(vertical: 12.h, horizontal: 4.w),
            decoration: BoxDecoration(
              color:
                  selected
                      ? AppColors.primary.withValues(alpha: 0.10)
                      : AppColors.surface,
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(
                color: selected ? AppColors.primary : AppColors.line,
                width: selected ? 1.5 : 1,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                BillBrandMark(
                  label: mark,
                  color: brandColor,
                  size: 36.w,
                  icon: markIcon,
                ),
                SizedBox(height: 8.h),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color:
                        selected
                            ? AppColors.textPrimary
                            : AppColors.textSecondary,
                    fontSize: 12.sp,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Lays provider tiles out in equal-width columns.
class BillTileGrid extends StatelessWidget {
  const BillTileGrid({super.key, required this.children, this.columns = 4});

  final List<Widget> children;
  final int columns;

  @override
  Widget build(BuildContext context) {
    final gap = 10.w;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final child in children) SizedBox(width: width, child: child),
          ],
        );
      },
    );
  }
}

/// Pill chip for filters and plan groups.
class BillChip extends StatelessWidget {
  const BillChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        borderRadius: BorderRadius.circular(AppRadius.pill),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 8.h),
          decoration: BoxDecoration(
            color:
                selected
                    ? AppColors.primary.withValues(alpha: 0.13)
                    : AppColors.surface,
            borderRadius: BorderRadius.circular(AppRadius.pill),
            border: Border.all(
              color:
                  selected
                      ? AppColors.primary.withValues(alpha: 0.6)
                      : AppColors.line,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? AppColors.primary : AppColors.textSecondary,
              fontSize: 13.sp,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

/// Horizontally scrolling row of [BillChip]s.
class BillChipRow extends StatelessWidget {
  const BillChipRow({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      child: Row(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) SizedBox(width: 8.w),
            children[i],
          ],
        ],
      ),
    );
  }
}

/// "Value / You pay ≈ N sats" summary. The sats quote is fetched once per
/// amount instead of on every rebuild.
class BillQuoteCard extends StatefulWidget {
  const BillQuoteCard({
    super.key,
    required this.amountNaira,
    required this.label,
    this.detail,
    this.retailNaira,
  });

  final double amountNaira;

  /// e.g. "Airtime value".
  final String label;

  /// Optional line under the label, e.g. the plan name.
  final String? detail;

  /// When higher than [amountNaira], shows the saving.
  final double? retailNaira;

  @override
  State<BillQuoteCard> createState() => _BillQuoteCardState();
}

class _BillQuoteCardState extends State<BillQuoteCard> {
  late Future<int> _sats;

  @override
  void initState() {
    super.initState();
    _sats = VtuService.nairaToSats(widget.amountNaira);
  }

  @override
  void didUpdateWidget(BillQuoteCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.amountNaira != widget.amountNaira) {
      _sats = VtuService.nairaToSats(widget.amountNaira);
    }
  }

  @override
  Widget build(BuildContext context) {
    final retail = widget.retailNaira;
    final saving =
        retail != null && retail > widget.amountNaira
            ? retail - widget.amountNaira
            : null;
    return SabiCard(
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(widget.label, style: AppText.label),
                    if (widget.detail != null) ...[
                      SizedBox(height: 2.h),
                      Text(widget.detail!, style: AppText.caption),
                    ],
                  ],
                ),
              ),
              Text(billNaira(widget.amountNaira), style: AppText.title),
            ],
          ),
          if (saving != null) ...[
            SizedBox(height: 10.h),
            Row(
              children: [
                Expanded(child: Text('You save', style: AppText.label)),
                Text(
                  billNaira(saving),
                  style: AppText.title.copyWith(color: AppColors.accentGreen),
                ),
              ],
            ),
          ],
          Padding(
            padding: EdgeInsets.symmetric(vertical: 12.h),
            child: const Divider(height: 1, color: AppColors.line),
          ),
          Row(
            children: [
              Expanded(child: Text('You pay', style: AppText.label)),
              Icon(Iconsax.flash_1, color: AppColors.primary, size: 15.sp),
              SizedBox(width: 4.w),
              FutureBuilder<int>(
                future: _sats,
                builder: (context, snapshot) {
                  final text =
                      snapshot.hasData
                          ? '≈ ${sabiSats(snapshot.data!)}'
                          : snapshot.hasError
                          ? 'Rate unavailable'
                          : '…';
                  return Text(
                    text,
                    style: AppText.title.copyWith(color: AppColors.primary),
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Green confirmation that a meter or smartcard was found.
class BillVerifiedCard extends StatelessWidget {
  const BillVerifiedCard({
    super.key,
    required this.name,
    this.lines = const [],
    this.title = 'Verified customer',
  });

  final String name;
  final List<String> lines;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(14.w),
      decoration: BoxDecoration(
        color: AppColors.accentGreen.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.accentGreen.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Iconsax.tick_circle, color: AppColors.accentGreen, size: 20.sp),
          SizedBox(width: 10.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: AppColors.accentGreen,
                    fontSize: 12.sp,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: 4.h),
                Text(name, style: AppText.title),
                for (final line in lines)
                  if (line.trim().isNotEmpty)
                    Padding(
                      padding: EdgeInsets.only(top: 3.h),
                      child: Text(
                        line,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.caption,
                      ),
                    ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Prominent, copyable prepaid electricity token.
class BillTokenCard extends StatelessWidget {
  const BillTokenCard({super.key, required this.token, this.compact = false});

  final String token;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final formatted = billFormatToken(token);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => sabiCopy(context, token.replaceAll(' ', ''), 'Token'),
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: Ink(
          padding: EdgeInsets.all(compact ? 12.w : 16.w),
          decoration: BoxDecoration(
            color: AppColors.accentYellow.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(
              color: AppColors.accentYellow.withValues(alpha: 0.35),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Meter token',
                      style: TextStyle(
                        color: AppColors.accentYellow,
                        fontSize: 12.sp,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(height: 6.h),
                    Text(
                      formatted,
                      style: AppText.display(
                        compact ? 16.sp : 20.sp,
                      ).copyWith(letterSpacing: 0.6, height: 1.3),
                    ),
                    if (!compact) ...[
                      SizedBox(height: 6.h),
                      Text(
                        'Enter this on your meter keypad. Tap to copy.',
                        style: AppText.caption,
                      ),
                    ],
                  ],
                ),
              ),
              SizedBox(width: 8.w),
              Icon(Iconsax.copy, color: AppColors.accentYellow, size: 20.sp),
            ],
          ),
        ),
      ),
    );
  }
}

/// Centred spinner with a caption, for inline loading.
class BillLoading extends StatelessWidget {
  const BillLoading(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 28.h),
      child: Column(
        children: [
          SizedBox(
            width: 24.w,
            height: 24.w,
            child: const CircularProgressIndicator(
              strokeWidth: 2.4,
              color: AppColors.primary,
            ),
          ),
          SizedBox(height: 12.h),
          Text(message, style: AppText.caption),
        ],
      ),
    );
  }
}

/// Empty / placeholder block with an icon, text and optional action.
class BillEmpty extends StatelessWidget {
  const BillEmpty({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return SabiCard(
      padding: EdgeInsets.symmetric(horizontal: 20.w, vertical: 28.h),
      child: Column(
        children: [
          SabiToneIcon(icon: icon, tone: SabiTone.neutral, size: 48.w),
          SizedBox(height: 14.h),
          Text(title, style: AppText.title, textAlign: TextAlign.center),
          if (message != null) ...[
            SizedBox(height: 6.h),
            Text(message!, style: AppText.body, textAlign: TextAlign.center),
          ],
          if (action != null) ...[SizedBox(height: 14.h), action!],
        ],
      ),
    );
  }
}

/// Small spinner sized for a field suffix.
class BillFieldSpinner extends StatelessWidget {
  const BillFieldSpinner({super.key});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 40.w,
      height: 40.w,
      child: Center(
        child: SizedBox(
          width: 18.w,
          height: 18.w,
          child: const CircularProgressIndicator(
            strokeWidth: 2,
            color: AppColors.primary,
          ),
        ),
      ),
    );
  }
}
