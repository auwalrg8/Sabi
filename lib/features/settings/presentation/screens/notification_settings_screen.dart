import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_payment.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_settings.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_surfaces.dart';
import 'package:sabi_wallet/services/firebase/firebase_notification_providers.dart';

/// Which push notifications Sabi shows, and how.
class NotificationSettingsScreen extends ConsumerWidget {
  const NotificationSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(notificationPreferencesProvider);
    final notifier = ref.read(notificationPreferencesProvider.notifier);

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            const SabiTopBar(title: 'Notifications'),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(20.w, 12.h, 20.w, 32.h),
                children: [
                  SabiSettingsGroup(
                    title: 'Tell me about',
                    children: [
                      SabiSettingsRow.toggle(
                        icon: Iconsax.flash_1,
                        title: 'Payments',
                        subtitle: 'When you receive Bitcoin',
                        value: prefs.paymentsEnabled,
                        onChanged: notifier.setPaymentsEnabled,
                      ),
                      SabiSettingsRow.toggle(
                        icon: Iconsax.receipt_2,
                        tone: SabiTone.purple,
                        title: 'Bills',
                        subtitle: 'Airtime, data, electricity and cable TV',
                        value: prefs.vtuEnabled,
                        onChanged: notifier.setVTUEnabled,
                      ),
                      SabiSettingsRow.toggle(
                        icon: Iconsax.message,
                        tone: SabiTone.green,
                        title: 'Social',
                        subtitle: 'Zaps and messages on Nostr',
                        value: prefs.socialEnabled,
                        onChanged: notifier.setSocialEnabled,
                      ),
                    ],
                  ),
                  SizedBox(height: 24.h),
                  SabiSettingsGroup(
                    title: 'Alerts',
                    children: [
                      SabiSettingsRow.toggle(
                        icon: Iconsax.volume_high,
                        tone: SabiTone.neutral,
                        title: 'Sound',
                        value: prefs.soundEnabled,
                        onChanged: notifier.setSoundEnabled,
                      ),
                      SabiSettingsRow.toggle(
                        icon: Iconsax.mobile,
                        tone: SabiTone.neutral,
                        title: 'Vibration',
                        value: prefs.vibrationEnabled,
                        onChanged: notifier.setVibrationEnabled,
                      ),
                      SabiSettingsRow.toggle(
                        icon: Iconsax.notification_status,
                        tone: SabiTone.neutral,
                        title: 'App icon badge',
                        subtitle: 'Show the unread count on the app icon',
                        value: prefs.badgeEnabled,
                        onChanged: notifier.setBadgeEnabled,
                      ),
                    ],
                  ),
                  SizedBox(height: 16.h),
                  const SabiNotice(
                    icon: Iconsax.info_circle,
                    tone: SabiTone.neutral,
                    message:
                        'To turn off all notifications, use your phone\'s '
                        'settings for Sabi.',
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
