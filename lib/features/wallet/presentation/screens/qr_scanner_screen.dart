import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';

/// Camera QR scanner. Pops with the scanned (or pasted) text.
class QRScannerScreen extends StatefulWidget {
  const QRScannerScreen({super.key});

  @override
  State<QRScannerScreen> createState() => _QRScannerScreenState();
}

class _QRScannerScreenState extends State<QRScannerScreen> {
  final MobileScannerController controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  bool _isProcessing = false;
  bool _torchEnabled = false;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void _finish(String code) {
    if (_isProcessing) return;
    setState(() => _isProcessing = true);
    HapticFeedback.mediumImpact();
    Navigator.pop(context, code);
  }

  void _handleBarcode(BarcodeCapture capture) {
    for (final barcode in capture.barcodes) {
      final code = barcode.rawValue;
      if (code != null && code.isNotEmpty) {
        _finish(code);
        break;
      }
    }
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (!mounted) return;
    if (text.isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Clipboard is empty')));
      return;
    }
    _finish(text);
  }

  Future<void> _toggleTorch() async {
    try {
      await controller.toggleTorch();
      setState(() => _torchEnabled = !_torchEnabled);
    } catch (e) {
      LoggerService.warn('Torch error: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          MobileScanner(controller: controller, onDetect: _handleBarcode),
          Positioned.fill(
            child: CustomPaint(painter: ScannerOverlayPainter()),
          ),
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(20.w, 8.h, 20.w, 0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _GlassButton(
                        icon: Iconsax.close_circle,
                        tooltip: 'Close',
                        onTap: () => Navigator.pop(context),
                      ),
                      _GlassButton(
                        icon: _torchEnabled ? Iconsax.flash_15 : Iconsax.flash_1,
                        tooltip: _torchEnabled ? 'Torch off' : 'Torch on',
                        active: _torchEnabled,
                        onTap: _toggleTorch,
                      ),
                    ],
                  ),
                ),
                SizedBox(height: 28.h),
                Text('Scan to pay', style: AppText.h1),
                SizedBox(height: 8.h),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: 40.w),
                  child: Text(
                    'Point your camera at a Lightning or Bitcoin QR code.',
                    textAlign: TextAlign.center,
                    style: AppText.body.copyWith(color: Colors.white70),
                  ),
                ),
                const Spacer(),
                Padding(
                  padding: EdgeInsets.only(bottom: 28.h),
                  child: Material(
                    color: Colors.white.withValues(alpha: 0.12),
                    shape: const StadiumBorder(
                      side: BorderSide(color: Colors.white24),
                    ),
                    child: InkWell(
                      customBorder: const StadiumBorder(),
                      onTap: _paste,
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 20.w,
                          vertical: 12.h,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Iconsax.clipboard_text,
                              color: Colors.white,
                              size: 18.sp,
                            ),
                            SizedBox(width: 8.w),
                            Text(
                              'Paste from clipboard',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 14.sp,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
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

class _GlassButton extends StatelessWidget {
  const _GlassButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color:
            active ? AppColors.primary : Colors.black.withValues(alpha: 0.4),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14.r),
          side: const BorderSide(color: Colors.white24),
        ),
        child: InkWell(
          customBorder: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14.r),
          ),
          onTap: onTap,
          child: SizedBox(
            width: 44.w,
            height: 44.w,
            child: Icon(
              icon,
              size: 20.sp,
              color: active ? AppColors.onPrimary : Colors.white,
            ),
          ),
        ),
      ),
    );
  }
}

/// Dims everything outside a centred square and draws orange corners.
class ScannerOverlayPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final double scanSize = size.width * 0.7;
    final double left = (size.width - scanSize) / 2;
    final double top = (size.height - scanSize) / 2;
    final Rect scanArea = Rect.fromLTWH(left, top, scanSize, scanSize);
    const radius = 24.0;

    canvas.drawPath(
      Path.combine(
        PathOperation.difference,
        Path()..addRect(Offset.zero & size),
        Path()..addRRect(
          RRect.fromRectAndRadius(scanArea, const Radius.circular(radius)),
        ),
      ),
      Paint()..color = Colors.black.withValues(alpha: 0.6),
    );

    final corner =
        Paint()
          ..color = AppColors.primary
          ..strokeWidth = 4
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke;
    const len = 34.0;
    final r = scanArea;

    // Each corner: straight edge, rounded bend, straight edge.
    canvas.drawPath(
      Path()
        ..moveTo(r.left, r.top + len)
        ..lineTo(r.left, r.top + radius)
        ..arcToPoint(
          Offset(r.left + radius, r.top),
          radius: const Radius.circular(radius),
        )
        ..lineTo(r.left + len, r.top),
      corner,
    );
    canvas.drawPath(
      Path()
        ..moveTo(r.right - len, r.top)
        ..lineTo(r.right - radius, r.top)
        ..arcToPoint(
          Offset(r.right, r.top + radius),
          radius: const Radius.circular(radius),
        )
        ..lineTo(r.right, r.top + len),
      corner,
    );
    canvas.drawPath(
      Path()
        ..moveTo(r.right, r.bottom - len)
        ..lineTo(r.right, r.bottom - radius)
        ..arcToPoint(
          Offset(r.right - radius, r.bottom),
          radius: const Radius.circular(radius),
        )
        ..lineTo(r.right - len, r.bottom),
      corner,
    );
    canvas.drawPath(
      Path()
        ..moveTo(r.left + len, r.bottom)
        ..lineTo(r.left + radius, r.bottom)
        ..arcToPoint(
          Offset(r.left, r.bottom - radius),
          radius: const Radius.circular(radius),
        )
        ..lineTo(r.left, r.bottom - len),
      corner,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
