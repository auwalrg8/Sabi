import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';

/// Modal bottom sheet in the Sabi style: `surfaceCard` fill, 24px top
/// corners, a drag handle, safe-area and keyboard padding.
///
/// [builder] returns only the sheet's content; it is laid out in a column
/// that is as tall as its children (scrollable when [scrollable] is true,
/// for content that may not fit, e.g. with the keyboard open).
Future<T?> showSabiBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isDismissible = true,
  bool enableDrag = true,
  bool scrollable = false,
  EdgeInsetsGeometry? padding,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    // Slides up ~300ms with a slight spring; instant with reduce motion.
    sheetAnimationStyle: AppMotion.sheetStyle(context),
    backgroundColor: AppColors.surfaceCard,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(AppRadius.card),
      ),
    ),
    builder: (sheetContext) {
      final body = Padding(
        padding: padding ?? EdgeInsets.fromLTRB(20.w, 4.h, 20.w, 16.h),
        child: builder(sheetContext),
      );
      return Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(sheetContext).viewInsets.bottom,
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (enableDrag) const SabiDragHandle(),
              Flexible(
                child: scrollable ? SingleChildScrollView(child: body) : body,
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Small rounded bar at the top of a bottom sheet.
class SabiDragHandle extends StatelessWidget {
  const SabiDragHandle({super.key});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        margin: EdgeInsets.only(top: 10.h, bottom: 14.h),
        width: 38.w,
        height: 4.h,
        decoration: BoxDecoration(
          color: AppColors.surfacePressed,
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
      ),
    );
  }
}
