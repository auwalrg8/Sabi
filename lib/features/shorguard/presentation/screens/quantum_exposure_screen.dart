import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/core/services/secure_storage_service.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/profile/presentation/widgets/security_status_card.dart';
import 'package:sabi_wallet/features/shorguard/application/exposure_checker.dart';
import 'package:sabi_wallet/features/shorguard/data/shorguard_service.dart';
import 'package:sabi_wallet/features/shorguard/domain/exposure_report.dart';
import 'package:sabi_wallet/features/shorguard/domain/exposure_request.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/qr_scanner_screen.dart';

/// Shown at the top of the screen. Kept honest on purpose.
const quantumExposureBanner =
    'Offline check powered by Shorguard (draft BIP-362). Quantum computers '
    'cannot break Bitcoin today — these are public-key exposure levels, not '
    'a risk score.';

/// Badge colour for each level.
SabiTone exposureTone(ExposureLevel level) => switch (level) {
  ExposureLevel.exposedAtRest => SabiTone.red,
  ExposureLevel.exposedOnSpend => SabiTone.yellow,
  ExposureLevel.notExposed => SabiTone.green,
  ExposureLevel.undetermined => SabiTone.neutral,
};

/// Opens the scanner and returns the scanned text. Overridable so tests
/// don't need a camera.
typedef ScanLauncher = Future<String?> Function(BuildContext context);

Future<String?> _openScanner(BuildContext context) =>
    Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const QRScannerScreen()),
    );

/// Quantum exposure check: classifies Bitcoin outputs by public-key exposure
/// with Shorguard, entirely on the device.
class QuantumExposureScreen extends ConsumerStatefulWidget {
  const QuantumExposureScreen({super.key, this.scan = _openScanner});

  final ScanLauncher scan;

  @override
  ConsumerState<QuantumExposureScreen> createState() =>
      _QuantumExposureScreenState();
}

enum _Busy { none, receiveAddress, input }

class _QuantumExposureScreenState extends ConsumerState<QuantumExposureScreen> {
  final _input = TextEditingController();
  _Busy _busy = _Busy.none;
  String? _error;
  ExposureReport? _report;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _run(_Busy which, Future<ExposureReport> Function() check) async {
    if (_busy != _Busy.none) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = which;
      _error = null;
    });
    try {
      final report = await check();
      if (!mounted) return;
      setState(() => _report = report);
      _markChecked();
    } on ExposureInputException catch (e) {
      _fail(e.message);
    } on ShorguardException catch (e) {
      _fail(e.message);
    } on FormatException {
      _fail('The check finished but its report couldn\'t be read.');
    } catch (_) {
      _fail('Something went wrong. Try again.');
    } finally {
      if (mounted) setState(() => _busy = _Busy.none);
    }
  }

  /// Counts the check as done on the Profile "Wallet security" card. Only
  /// the time is stored, never the addresses or the report.
  Future<void> _markChecked() async {
    try {
      await ref
          .read(secureStorageServiceProvider)
          .write(
            key: kQuantumCheckedKey,
            value: DateTime.now().toUtc().toIso8601String(),
          );
      ref.invalidate(walletSecurityProvider);
    } catch (e) {
      LoggerService.warn('Could not record the quantum check: ${e.runtimeType}');
    }
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _error = message;
      _report = null;
    });
  }

  Future<void> _checkReceiveAddress() => _run(_Busy.receiveAddress, () async {
    final address = await ref.read(receiveAddressLoaderProvider)();
    if (address == null || address.isEmpty) {
      throw const _NoAddress();
    }
    return ref
        .read(exposureCheckerProvider)
        .checkRequest(ExposureRequest.forAddress(address));
  });

  Future<void> _checkInput() =>
      _run(_Busy.input, () => ref.read(exposureCheckerProvider).check(_input.text));

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (!mounted || text.isEmpty) return;
    setState(() => _input.text = text);
  }

  Future<void> _scan() async {
    final code = await widget.scan(context);
    if (!mounted || code == null || code.trim().isEmpty) return;
    setState(() => _input.text = code.trim());
  }

  void _copyReport() {
    final report = _report;
    if (report == null) return;
    Clipboard.setData(ClipboardData(text: report.rawJson));
    HapticFeedback.lightImpact();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: AppColors.accentGreen,
          duration: Duration(seconds: 2),
          content: Text(
            'Report copied',
            style: TextStyle(color: AppColors.onPrimary),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final busy = _busy != _Busy.none;
    return Scaffold(
      backgroundColor: AppColors.bgCanvas,
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.fromLTRB(20.w, 8.h, 20.w, 32.h),
          children: [
            Row(
              children: [
                SabiHeaderButton(
                  icon: Iconsax.arrow_left,
                  tooltip: 'Back',
                  onTap: () => Navigator.pop(context),
                ),
                SizedBox(width: 12.w),
                Expanded(
                  child: Text('Quantum exposure check', style: AppText.h2),
                ),
              ],
            ),
            SizedBox(height: 20.h),
            const SabiNotice(
              icon: Iconsax.shield_tick,
              tone: SabiTone.purple,
              message: quantumExposureBanner,
            ),
            SizedBox(height: 16.h),
            SabiCard(
              padding: EdgeInsets.all(16.w),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Your Sabi receive address', style: AppText.title),
                  SizedBox(height: 4.h),
                  Text(
                    'Checks your on-chain receive address. Only the public '
                    'address is used.',
                    style: AppText.body,
                  ),
                  SizedBox(height: 14.h),
                  SabiButton(
                    label: 'Check my address',
                    icon: Iconsax.wallet_check,
                    loading: _busy == _Busy.receiveAddress,
                    onPressed: busy ? null : _checkReceiveAddress,
                  ),
                ],
              ),
            ),
            SizedBox(height: 16.h),
            SabiCard(
              padding: EdgeInsets.all(16.w),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Check something else', style: AppText.title),
                  SizedBox(height: 4.h),
                  Text(
                    'One or more addresses, an xpub or descriptor, or a raw '
                    'transaction. Never paste a recovery phrase or private '
                    'key.',
                    style: AppText.body,
                  ),
                  SizedBox(height: 14.h),
                  SabiTextField(
                    key: const Key('exposure-input'),
                    controller: _input,
                    hint: 'bc1q…, xpub…, wpkh(…) or 0200…',
                    keyboardType: TextInputType.multiline,
                    minLines: 3,
                    maxLines: 6,
                    private: true,
                    error: _error != null && _busy == _Busy.none,
                  ),
                  SizedBox(height: 10.h),
                  Row(
                    children: [
                      Expanded(
                        child: SabiButton(
                          label: 'Scan',
                          icon: Iconsax.scan_barcode,
                          secondary: true,
                          onPressed: busy ? null : _scan,
                        ),
                      ),
                      SizedBox(width: 10.w),
                      Expanded(
                        child: SabiButton(
                          label: 'Paste',
                          icon: Iconsax.clipboard_text,
                          secondary: true,
                          onPressed: busy ? null : _paste,
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: 10.h),
                  SabiButton(
                    label: 'Check exposure',
                    loading: _busy == _Busy.input,
                    onPressed: busy ? null : _checkInput,
                  ),
                ],
              ),
            ),
            if (_error != null) ...[
              SizedBox(height: 16.h),
              SabiNotice(
                key: const Key('exposure-error'),
                icon: Iconsax.danger,
                tone: SabiTone.red,
                message: _error!,
              ),
            ],
            if (_report != null) ...[
              SizedBox(height: 24.h),
              _ReportView(report: _report!, onCopy: _copyReport),
            ],
          ],
        ),
      ),
    );
  }
}

/// The wallet couldn't give an on-chain address.
class _NoAddress extends ExposureInputException {
  const _NoAddress() : super(ExposureInputProblem.empty);

  @override
  String get message =>
      'Your on-chain receive address isn\'t available yet. Open Receive → '
      'Bitcoin once, then try again.';
}

class _ReportView extends StatelessWidget {
  const _ReportView({required this.report, required this.onCopy});

  final ExposureReport report;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const Key('exposure-report'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Results', style: AppText.h2),
        SizedBox(height: 12.h),
        Wrap(
          spacing: 8.w,
          runSpacing: 8.h,
          children: [
            for (final level in ExposureLevel.values)
              if ((report.byLevel[level]?.count ?? 0) > 0)
                SabiBadge(
                  label: '${report.byLevel[level]!.count} ${level.label}',
                  tone: exposureTone(level),
                ),
          ],
        ),
        SizedBox(height: 12.h),
        if (report.outputs.isEmpty)
          const SabiNotice(
            icon: Iconsax.info_circle,
            tone: SabiTone.neutral,
            message: 'Nothing to classify in that input.',
          )
        else
          for (final output in report.outputs) ...[
            _OutputCard(output: output),
            SizedBox(height: 10.h),
          ],
        SizedBox(height: 6.h),
        _ScopeCard(report: report),
        SizedBox(height: 16.h),
        SabiButton(
          label: 'Copy JSON report',
          icon: Iconsax.copy,
          secondary: true,
          onPressed: onCopy,
        ),
        SizedBox(height: 12.h),
        Text(
          'Shorguard ${report.toolVersion} · BIP-362 draft '
          '${report.bip362DraftVersion} · ${report.network}',
          style: AppText.caption,
        ),
      ],
    );
  }
}

class _OutputCard extends StatelessWidget {
  const _OutputCard({required this.output});

  final ExposureOutput output;

  String get _title {
    final address = output.address;
    if (address != null && address.isNotEmpty) {
      return address.length > 28
          ? '${address.substring(0, 14)}…${address.substring(address.length - 10)}'
          : address;
    }
    if (output.txid != null) {
      return '${output.txid!.substring(0, 10)}…:${output.vout}';
    }
    return 'Output without address';
  }

  @override
  Widget build(BuildContext context) {
    final tone = exposureTone(output.level);
    return SabiCard(
      padding: EdgeInsets.all(14.w),
      borderColor: tone == SabiTone.neutral
          ? null
          : tone.color.withValues(alpha: 0.35),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _title,
                      style: AppText.title.copyWith(fontSize: 13.sp),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    SizedBox(height: 2.h),
                    Text(output.typeLabel, style: AppText.caption),
                  ],
                ),
              ),
              SizedBox(width: 8.w),
              SabiBadge(label: output.level.label, tone: tone),
            ],
          ),
          SizedBox(height: 10.h),
          Text(output.level.meaning, style: AppText.body),
          for (final reason in output.reasonTexts) ...[
            SizedBox(height: 6.h),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.only(top: 3.h),
                  child: Icon(
                    Iconsax.info_circle,
                    size: 14.sp,
                    color: AppColors.textTertiary,
                  ),
                ),
                SizedBox(width: 6.w),
                Expanded(child: Text(reason, style: AppText.caption)),
              ],
            ),
          ],
          if (output.action != ExposureAction.none) ...[
            SizedBox(height: 10.h),
            SabiNotice(
              icon: Iconsax.lamp_on,
              tone: tone,
              message: output.action.advice,
            ),
          ],
        ],
      ),
    );
  }
}

/// What was and wasn't checked, straight from the report.
class _ScopeCard extends StatelessWidget {
  const _ScopeCard({required this.report});

  final ExposureReport report;

  @override
  Widget build(BuildContext context) {
    Widget list(String title, List<String> items, IconData icon, Color color) =>
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: AppText.label),
            for (final item in items) ...[
              SizedBox(height: 6.h),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: EdgeInsets.only(top: 2.h),
                    child: Icon(icon, size: 14.sp, color: color),
                  ),
                  SizedBox(width: 6.w),
                  Expanded(child: Text(item, style: AppText.caption)),
                ],
              ),
            ],
          ],
        );

    return SabiCard(
      padding: EdgeInsets.all(14.w),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          list(
            'What was checked',
            report.counted,
            Iconsax.tick_circle,
            AppColors.accentGreen,
          ),
          SizedBox(height: 12.h),
          list(
            'What wasn\'t checked',
            report.notCounted,
            Iconsax.minus_cirlce,
            AppColors.textTertiary,
          ),
        ],
      ),
    );
  }
}
