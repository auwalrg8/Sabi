import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// "What is Nostr?" educational modal
/// Shows an explanation of Nostr for new users with key benefits
class WhatIsNostrModal extends StatelessWidget {
  final VoidCallback? onGetStarted;
  final bool showGetStartedButton;

  const WhatIsNostrModal({
    super.key,
    this.onGetStarted,
    this.showGetStartedButton = false,
  });

  /// Shows the modal as a bottom sheet
  static Future<void> show(
    BuildContext context, {
    VoidCallback? onGetStarted,
    bool showGetStartedButton = false,
  }) async {
    await showSabiBottomSheet<void>(
      context: context,
      // The modal scrolls itself so it can cap its height at 85%.
      padding: EdgeInsets.zero,
      builder:
          (context) => WhatIsNostrModal(
            onGetStarted: onGetStarted,
            showGetStartedButton: showGetStartedButton,
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.85,
      ),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20.w, 4.h, 20.w, 16.h),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header icon
            Center(
              child: SabiToneIcon(
                icon: Icons.lan_outlined,
                tone: SabiTone.purple,
                size: 72.w,
              ),
            ),
            SizedBox(height: 20.h),

            // Title
            Text(
              'What is Nostr?',
              style: AppText.h1,
              textAlign: TextAlign.center,
            ),
            SizedBox(height: 8.h),
            Text(
              'Notes and Other Stuff Transmitted by Relays',
              style: AppText.label.copyWith(fontStyle: FontStyle.italic),
              textAlign: TextAlign.center,
            ),
            SizedBox(height: 20.h),

            // Main explanation
            Text(
              'Nostr is a decentralized social protocol that gives you true ownership of your identity and data. Unlike traditional social media, no company controls your account.',
              style: AppText.body.copyWith(
                color: AppColors.textPrimary.withValues(alpha: 0.85),
              ),
            ),
            SizedBox(height: 20.h),

            // Feature cards
            _buildFeatureCard(
              icon: Icons.key,
              tone: SabiTone.yellow,
              title: 'Your Keys, Your Identity',
              description:
                  'Your identity is a cryptographic key pair. You own it forever - no one can ban or shadowban you.',
            ),
            SizedBox(height: 10.h),
            _buildFeatureCard(
              icon: Icons.hub_outlined,
              tone: SabiTone.green,
              title: 'Decentralized Network',
              description:
                  'Messages are sent through relays - independent servers anyone can run. Your data isn\'t locked in any one platform.',
            ),
            SizedBox(height: 10.h),
            _buildFeatureCard(
              icon: Icons.bolt,
              tone: SabiTone.orange,
              title: 'Bitcoin-Native',
              description:
                  'Send and receive Bitcoin tips instantly via Lightning. No intermediaries, no fees to platforms.',
            ),
            SizedBox(height: 10.h),
            _buildFeatureCard(
              icon: Icons.lock_outline,
              tone: SabiTone.purple,
              title: 'Censorship Resistant',
              description:
                  'No central authority can delete your posts or suspend your account. Your voice remains yours.',
            ),
            SizedBox(height: 10.h),
            _buildFeatureCard(
              icon: Icons.swap_horiz,
              tone: SabiTone.neutral,
              title: 'Portable & Interoperable',
              description:
                  'Use any Nostr app with the same identity. Switch apps anytime without losing followers or posts.',
            ),
            SizedBox(height: 20.h),

            // Key concepts
            SabiCard(
              color: AppColors.surfaceElevated,
              radius: AppRadius.nested,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('🔑 Key Concepts', style: AppText.title),
                  SizedBox(height: 12.h),
                  _buildKeyConceptRow(
                    'npub',
                    'Your public key - share this like a username',
                  ),
                  SizedBox(height: 8.h),
                  _buildKeyConceptRow(
                    'nsec',
                    'Your private key - NEVER share this!',
                  ),
                  SizedBox(height: 8.h),
                  _buildKeyConceptRow(
                    'Relays',
                    'Servers that store and forward your messages',
                  ),
                  SizedBox(height: 8.h),
                  _buildKeyConceptRow(
                    'Zaps',
                    'Bitcoin tips sent via Lightning Network',
                  ),
                ],
              ),
            ),
            SizedBox(height: 24.h),

            // Get Started button or Close button
            if (showGetStartedButton) ...[
              SabiPrimaryButton(
                label: 'Get Started',
                onPressed: () {
                  Navigator.pop(context);
                  onGetStarted?.call();
                },
              ),
              SizedBox(height: 4.h),
            ],
            Center(
              child: TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(
                  showGetStartedButton ? 'Maybe Later' : 'Got It',
                  style: AppText.label,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFeatureCard({
    required IconData icon,
    required SabiTone tone,
    required String title,
    required String description,
  }) {
    return SabiCard(
      color: AppColors.surfaceElevated,
      radius: AppRadius.nested,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SabiToneIcon(icon: icon, tone: tone),
          SizedBox(width: 12.w),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppText.title),
                SizedBox(height: 4.h),
                Text(
                  description,
                  style: AppText.label.copyWith(height: 1.4),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildKeyConceptRow(String term, String description) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: EdgeInsets.symmetric(horizontal: 8.w, vertical: 2.h),
          decoration: BoxDecoration(
            color: SabiTone.purple.soft,
            borderRadius: BorderRadius.circular(6.r),
          ),
          child: Text(
            term,
            style: TextStyle(
              fontSize: 12.sp,
              fontWeight: FontWeight.w600,
              color: SabiTone.purple.color,
              fontFamily: 'monospace',
            ),
          ),
        ),
        SizedBox(width: 8.w),
        Expanded(child: Text(description, style: AppText.label)),
      ],
    );
  }
}

/// Helper class to manage Nostr onboarding state
class NostrOnboardingManager {
  static const _hasSeenNostrIntroKey = 'has_seen_nostr_intro';
  static const _hasCompletedNostrSetupKey = 'has_completed_nostr_setup';

  /// Check if user has seen the Nostr intro
  static Future<bool> hasSeenIntro() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_hasSeenNostrIntroKey) ?? false;
  }

  /// Mark that user has seen the Nostr intro
  static Future<void> markIntroSeen() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_hasSeenNostrIntroKey, true);
  }

  /// Check if user has completed Nostr setup (has keys)
  static Future<bool> hasCompletedSetup() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_hasCompletedNostrSetupKey) ?? false;
  }

  /// Mark that user has completed Nostr setup
  static Future<void> markSetupComplete() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_hasCompletedNostrSetupKey, true);
  }

  /// Reset onboarding state (for testing)
  static Future<void> reset() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_hasSeenNostrIntroKey);
    await prefs.remove(_hasCompletedNostrSetupKey);
  }
}
