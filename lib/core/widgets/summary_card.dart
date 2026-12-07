import 'package:flutter/material.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_payment.dart';

/// Transaction summary card. Kept for existing callers; renders as a
/// [SabiDetailsCard] (label left, value right).
class SummaryCard extends StatelessWidget {
  final List<SummaryItem> items;
  final String? title;

  /// No longer used; the card uses the standard Sabi padding.
  final EdgeInsets? padding;

  const SummaryCard({super.key, required this.items, this.title, this.padding});

  @override
  Widget build(BuildContext context) {
    return SabiDetailsCard(
      title: title,
      rows: [
        for (final item in items)
          SabiDetail(
            item.label,
            item.subtitle == null ? item.value : '${item.value} · ${item.subtitle}',
            valueColor: item.valueColor,
            copyable: item.isCopyable,
            copyValue: item.value,
          ),
      ],
    );
  }
}

class SummaryItem {
  final String label;
  final String value;
  final String? subtitle;

  /// No longer shown; kept so existing callers compile.
  final IconData? icon;
  final Color? valueColor;
  final bool isHighlighted;
  final bool isCopyable;

  const SummaryItem({
    required this.label,
    required this.value,
    this.subtitle,
    this.icon,
    this.valueColor,
    this.isHighlighted = false,
    this.isCopyable = false,
  });
}
