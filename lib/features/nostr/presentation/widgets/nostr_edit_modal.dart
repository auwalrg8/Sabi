import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/nostr/services/nostr_service.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';

/// Bottom sheet content for editing Nostr keys (npub/nsec). Open it with
/// [NostrEditModal.show].
class NostrEditModal extends StatefulWidget {
  final String? initialNpub;
  final VoidCallback onSaved;

  const NostrEditModal({super.key, this.initialNpub, required this.onSaved});

  /// Shows the key editor in a Sabi bottom sheet.
  static Future<bool?> show(
    BuildContext context, {
    String? initialNpub,
    required VoidCallback onSaved,
  }) {
    return showSabiBottomSheet<bool>(
      context: context,
      scrollable: true,
      builder:
          (_) => NostrEditModal(initialNpub: initialNpub, onSaved: onSaved),
    );
  }

  @override
  State<NostrEditModal> createState() => _NostrEditModalState();
}

class _NostrEditModalState extends State<NostrEditModal> {
  final _npubController = TextEditingController();
  final _nsecController = TextEditingController();
  bool _isLoading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.initialNpub != null) {
      _npubController.text = widget.initialNpub!;
    }
  }

  Future<void> _handleSave() async {
    setState(() {
      _error = null;
      _isLoading = true;
    });

    try {
      final npub = _npubController.text.trim();
      final nsec = _nsecController.text.trim();

      if (npub.isEmpty && nsec.isEmpty) {
        throw Exception('Please enter npub or nsec');
      }

      // If only npub is provided, validate it
      if (nsec.isEmpty && npub.isNotEmpty) {
        if (!_isValidNpub(npub)) {
          throw Exception('Invalid npub format');
        }
        // Just save the npub (read-only mode)
        await NostrService.importKeys(nsec: '', npub: npub);
      } else if (nsec.isNotEmpty) {
        // Validate nsec and derive npub
        if (!_isValidNsec(nsec)) {
          throw Exception('Invalid nsec format');
        }

        final derivedNpub = NostrService.getPublicKeyFromNsec(nsec);
        if (derivedNpub == null) {
          throw Exception('Could not derive public key from private key');
        }

        // If the user typed both, verify they match. The npub filled in for
        // the current identity doesn't count: pasting another nsec replaces
        // that identity, and its npub comes from the nsec.
        final typedNpub = npub != (widget.initialNpub ?? '').trim();
        if (typedNpub && npub.isNotEmpty && npub != derivedNpub) {
          throw Exception('nsec and npub do not match');
        }

        await NostrService.importKeys(nsec: nsec, npub: derivedNpub);
      }

      if (mounted) {
        final messenger = ScaffoldMessenger.of(context);
        widget.onSaved();
        Navigator.pop(context);
        messenger.showSnackBar(
          const SnackBar(
            content: Text(
              'Nostr keys saved successfully! ⚡',
              style: TextStyle(color: AppColors.textPrimary),
            ),
            backgroundColor: AppColors.statusSuccess,
            behavior: SnackBarBehavior.floating,
            duration: Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      setState(() {
        _error = e.toString().replaceAll('Exception: ', '');
      });
      LoggerService.error('❌ Error saving Nostr keys: $e');
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  void _handleQRScan() async {
    final result = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const _QRScannerScreen()),
    );

    if (result != null && result.isNotEmpty) {
      // Parse QR result - could be npub, nsec, or nprofile
      if (result.startsWith('npub1')) {
        setState(() => _npubController.text = result);
      } else if (result.startsWith('nsec1')) {
        setState(() => _nsecController.text = result);
      } else if (result.startsWith('nostr:')) {
        // Handle nostr: protocol
        final content = result.replaceFirst('nostr:', '');
        if (content.startsWith('npub1')) {
          setState(() => _npubController.text = content);
        } else if (content.startsWith('nsec1')) {
          setState(() => _nsecController.text = content);
        }
      }
    }
  }

  bool _isValidNpub(String npub) {
    return npub.startsWith('npub1') && npub.length > 50;
  }

  bool _isValidNsec(String nsec) {
    return nsec.startsWith('nsec1') && nsec.length > 50;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Header
        Row(
          children: [
            Expanded(child: Text('Nostr Keys', style: AppText.h2)),
            IconButton(
              icon: const Icon(Icons.close, color: AppColors.textSecondary),
              onPressed: () => Navigator.pop(context),
            ),
          ],
        ),
        SizedBox(height: 12.h),

        // npub field
        Text('Nostr Public Key (npub)', style: AppText.label),
        SizedBox(height: 8.h),
        _KeyField(controller: _npubController, hint: 'npub1...'),
        SizedBox(height: 14.h),

        // nsec field
        Text('Nostr Private Key (nsec)', style: AppText.label),
        SizedBox(height: 8.h),
        _KeyField(
          controller: _nsecController,
          hint: 'nsec1... (keep this secret!)',
          obscure: true,
        ),
        SizedBox(height: 14.h),

        // QR scanner button
        SabiSecondaryButton(
          label: 'Scan QR',
          icon: Icons.qr_code_2,
          onPressed: _isLoading ? null : _handleQRScan,
        ),
        SizedBox(height: 16.h),

        // Error message
        if (_error != null) ...[
          SabiNotice(
            icon: Icons.error_outline,
            tone: SabiTone.red,
            message: _error!,
          ),
          SizedBox(height: 16.h),
        ],

        // Save button
        SabiPrimaryButton(
          label: 'Save Keys',
          loading: _isLoading,
          onPressed: _handleSave,
        ),
      ],
    );
  }

  @override
  void dispose() {
    _npubController.dispose();
    _nsecController.dispose();
    super.dispose();
  }
}

/// Key input on `surfaceElevated` (the sheet itself is `surfaceCard`).
/// No autocorrect or keyboard suggestions, so keys are never learned.
class _KeyField extends StatelessWidget {
  const _KeyField({
    required this.controller,
    required this.hint,
    this.obscure = false,
  });

  final TextEditingController controller;
  final String hint;
  final bool obscure;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      obscureText: obscure,
      keyboardType: TextInputType.text,
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      cursorColor: AppColors.textPrimary,
      style: TextStyle(
        color: AppColors.textPrimary,
        fontSize: 14.sp,
        fontWeight: FontWeight.w500,
      ),
      decoration: InputDecoration(
        isDense: true,
        hintText: hint,
        hintStyle: TextStyle(color: AppColors.textTertiary, fontSize: 14.sp),
        filled: true,
        fillColor: AppColors.surfaceElevated,
        contentPadding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 16.h),
        border: OutlineInputBorder(
          borderSide: BorderSide.none,
          borderRadius: BorderRadius.circular(AppRadius.nested),
        ),
        enabledBorder: OutlineInputBorder(
          borderSide: BorderSide.none,
          borderRadius: BorderRadius.circular(AppRadius.nested),
        ),
        focusedBorder: OutlineInputBorder(
          borderSide: BorderSide.none,
          borderRadius: BorderRadius.circular(AppRadius.nested),
        ),
      ),
    );
  }
}

/// Simple QR scanner screen
class _QRScannerScreen extends StatefulWidget {
  const _QRScannerScreen();

  @override
  State<_QRScannerScreen> createState() => _QRScannerScreenState();
}

class _QRScannerScreenState extends State<_QRScannerScreen> {
  late MobileScannerController controller;

  @override
  void initState() {
    super.initState();
    controller = MobileScannerController();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: AppColors.bgCanvas,
        title: const Text('Scan Nostr QR Code'),
        elevation: 0,
      ),
      backgroundColor: AppColors.bgCanvas,
      body: MobileScanner(
        controller: controller,
        onDetect: (capture) {
          final List<Barcode> barcodes = capture.barcodes;
          if (barcodes.isNotEmpty) {
            final barcode = barcodes.first;
            if (barcode.rawValue != null) {
              Navigator.pop(context, barcode.rawValue);
            }
          }
        },
      ),
    );
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }
}
