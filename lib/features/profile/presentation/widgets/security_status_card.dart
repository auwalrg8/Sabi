import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/services/secure_storage_service.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/profile/presentation/providers/settings_provider.dart';

/// Secure-storage key set when the quantum exposure check (Shorguard) has
/// produced a report at least once: the ISO time of the last run.
const String kQuantumCheckedKey = 'shorguard_last_checked';

/// The steps of the "Wallet security" card, in the order they should be
/// done.
enum SecurityStep {
  backup('Back up recovery phrase', 'Write down your 12 words', Iconsax.shield_tick),
  pin('Create a PIN', 'Protect the app and bigger payments', Iconsax.lock_1),
  biometrics(
    'Turn on biometrics',
    'Unlock with fingerprint or face',
    Iconsax.finger_scan,
  ),
  quantum(
    'Run the quantum exposure check',
    'See which addresses reveal their public key',
    Iconsax.security_safe,
  );

  const SecurityStep(this.title, this.subtitle, this.icon);

  final String title;
  final String subtitle;
  final IconData icon;
}

/// Which [SecurityStep]s are done.
@immutable
class WalletSecurityStatus {
  const WalletSecurityStatus(this.done);

  final Set<SecurityStep> done;

  int get doneCount => done.length;
  int get total => SecurityStep.values.length;
  double get progress => total == 0 ? 0 : doneCount / total;
  bool get complete => doneCount == total;

  /// The first step that is not done yet (the one with "Continue").
  SecurityStep? get next {
    for (final s in SecurityStep.values) {
      if (!done.contains(s)) return s;
    }
    return null;
  }
}

/// Reads the wallet's security state: backup status, PIN, biometric login
/// and whether the quantum check has been run. Refresh it with
/// `ref.invalidate(walletSecurityProvider)` after returning from a step.
final walletSecurityProvider = FutureProvider<WalletSecurityStatus>((
  ref,
) async {
  final storage = ref.watch(secureStorageServiceProvider);
  final biometrics = ref.watch(
    settingsNotifierProvider.select((s) => s.biometricEnabled),
  );
  final backup = await storage.getBackupStatus();
  final hasPin = await storage.hasPinCode();
  final quantum = await storage.read(key: kQuantumCheckedKey);
  return WalletSecurityStatus({
    // Only a verified recovery phrase counts (same rule as Backup & recovery).
    if (backup == 'seed') SecurityStep.backup,
    if (hasPin) SecurityStep.pin,
    // Biometric login only unlocks the PIN lock, so it counts with a PIN.
    if (hasPin && biometrics) SecurityStep.biometrics,
    if (quantum != null && quantum.isNotEmpty) SecurityStep.quantum,
  });
});

/// "Wallet security" card: a thin progress bar, "2 of 4 done" and one row
/// per step. Done steps show a green check; the next step shows a white
/// "Continue" pill. Tapping a step calls [onOpen].
class SecurityStatusCard extends StatelessWidget {
  const SecurityStatusCard({
    super.key,
    required this.status,
    required this.onOpen,
  });

  final WalletSecurityStatus status;
  final ValueChanged<SecurityStep> onOpen;

  @override
  Widget build(BuildContext context) {
    final next = status.next;
    return SabiCard(
      key: const ValueKey('security_status_card'),
      color: AppColors.surfaceCard,
      padding: EdgeInsets.fromLTRB(18.w, 18.h, 18.w, 10.h),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('Wallet security', style: AppText.title)),
              Text(
                status.complete
                    ? 'All done'
                    : '${status.doneCount} of ${status.total} done',
                key: const ValueKey('security_count'),
                style: AppText.label.copyWith(
                  color:
                      status.complete
                          ? AppColors.statusSuccess
                          : AppColors.textSecondary,
                ),
              ),
            ],
          ),
          SizedBox(height: 12.h),
          Semantics(
            label: '${status.doneCount} of ${status.total} security steps done',
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.pill),
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: status.progress),
                duration: AppMotion.of(context, const Duration(milliseconds: 500)),
                curve: Curves.easeOutCubic,
                builder:
                    (_, value, __) => LinearProgressIndicator(
                      key: const ValueKey('security_progress'),
                      value: value,
                      minHeight: 4,
                      backgroundColor: AppColors.surfaceElevated,
                      color: AppColors.statusSuccess,
                    ),
              ),
            ),
          ),
          SizedBox(height: 8.h),
          for (final step in SecurityStep.values)
            _StepRow(
              key: ValueKey('security_step_${step.name}'),
              step: step,
              done: status.done.contains(step),
              isNext: step == next,
              onTap: () => onOpen(step),
            ),
        ],
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({
    super.key,
    required this.step,
    required this.done,
    required this.isNext,
    required this.onTap,
  });

  final SecurityStep step;
  final bool done;
  final bool isNext;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '${step.title}, ${done ? 'done' : 'not done'}',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.nested),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 8.h),
            child: Row(
              children: [
                Container(
                  width: 32.w,
                  height: 32.w,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color:
                        done
                            ? AppColors.statusSuccess
                            : AppColors.surfaceElevated,
                  ),
                  child: Icon(
                    done ? Icons.check_rounded : step.icon,
                    key: ValueKey('security_check_${step.name}_$done'),
                    size: done ? 18.sp : 16.sp,
                    color: done ? AppColors.bgCanvas : AppColors.textPrimary,
                  ),
                ),
                SizedBox(width: 12.w),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        step.title,
                        style: AppText.label.copyWith(
                          color:
                              done
                                  ? AppColors.textSecondary
                                  : AppColors.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (!done) ...[
                        SizedBox(height: 2.h),
                        Text(step.subtitle, style: AppText.caption),
                      ],
                    ],
                  ),
                ),
                if (isNext)
                  SabiPrimaryButton(
                    key: const ValueKey('security_continue'),
                    label: 'Continue',
                    expand: false,
                    onPressed: onTap,
                  )
                else if (!done)
                  Icon(
                    Iconsax.arrow_right_3,
                    size: 16.sp,
                    color: AppColors.textSecondary,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
