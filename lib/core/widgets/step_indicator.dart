import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:sabi_wallet/core/constants/colors.dart';

/// Progress for multi-step flows: one bar per step, filled up to the
/// current step, with optional labels underneath.
class StepIndicator extends StatelessWidget {
  final int currentStep;
  final int totalSteps;
  final List<String>? stepLabels;

  const StepIndicator({
    super.key,
    required this.currentStep,
    required this.totalSteps,
    this.stepLabels,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Step ${currentStep + 1} of $totalSteps',
      child: Row(
        children: [
          for (var i = 0; i < totalSteps; i++) ...[
            if (i > 0) SizedBox(width: 6.w),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 300),
                    curve: Curves.easeOut,
                    height: 4.h,
                    decoration: BoxDecoration(
                      color:
                          i <= currentStep
                              ? AppColors.textPrimary
                              : AppColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(4.r),
                    ),
                  ),
                  if (stepLabels != null && i < stepLabels!.length) ...[
                    SizedBox(height: 6.h),
                    Text(
                      stepLabels![i],
                      style: TextStyle(
                        fontSize: 11.sp,
                        fontWeight:
                            i == currentStep ? FontWeight.w700 : FontWeight.w500,
                        color:
                            i == currentStep
                                ? AppColors.textPrimary
                                : i < currentStep
                                ? AppColors.textSecondary
                                : AppColors.textMuted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
