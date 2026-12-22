import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/cashu/application/ecash_service.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mint_info.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mint_profile.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mints.dart';
import 'package:sabi_wallet/features/sako/presentation/sako_providers.dart';
import 'package:url_launcher/url_launcher.dart';

/// Shown when adding a mint and on the Add screen for a real mint.
const ecashMintRiskCopy =
    'This mint holds your sats. If it goes offline, disappears or is hacked '
    'you can lose them. Only add mints you trust and keep amounts small. '
    'Sabi does not run or vouch for any mint.';

class EcashMintRiskNotice extends StatelessWidget {
  const EcashMintRiskNotice({super.key});

  @override
  Widget build(BuildContext context) => const SabiNotice(
    key: Key('ecash-mint-risk'),
    icon: Iconsax.warning_2,
    tone: SabiTone.red,
    message: ecashMintRiskCopy,
  );
}

Widget _page(BuildContext context, String title, List<Widget> children) =>
    Scaffold(
      backgroundColor: AppColors.bgCanvas,
      body: SafeArea(
        child: Column(
          children: [
            SabiTopBar(
              title: title,
              onBack: () => Navigator.of(context).maybePop(),
            ),
            Expanded(
              child: ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.fromLTRB(20.w, 8.h, 20.w, 32.h),
                children: children,
              ),
            ),
          ],
        ),
      ),
    );

// ---------------------------------------------------------------------------
// Mint picker (bottom sheet) and mint detail screen.
// ---------------------------------------------------------------------------

/// Opens the mint picker: every mint with its icon, URL, status, balance
/// and a "Default" pill, plus "Add mint by URL". Tapping a mint opens its
/// detail screen. Resolves when the sheet closes.
Future<void> showEcashMintPicker(BuildContext context, EcashService service) =>
    showSabiBottomSheet<void>(
      context: context,
      scrollable: true,
      builder: (ctx) => EcashMintPicker(service: service),
    );

/// Content of the mint picker sheet.
class EcashMintPicker extends StatefulWidget {
  const EcashMintPicker({super.key, required this.service});

  final EcashService service;

  @override
  State<EcashMintPicker> createState() => _EcashMintPickerState();
}

class _EcashMintPickerState extends State<EcashMintPicker> {
  List<EcashMintBalance>? _mints;
  String? _error;

  EcashService get _service => widget.service;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final mints = await _service.mintBalances();
      if (mounted) setState(() => _mints = mints);
    } catch (e) {
      if (mounted) setState(() => _error = ecashErrorMessage(e));
    }
  }

  Future<void> _openDetail(EcashMint mint) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EcashMintDetailScreen(service: _service, url: mint.url),
      ),
    );
    await _load();
  }

  Future<void> _add() async {
    await Navigator.of(context).push(
      MaterialPageRoute<bool>(
        builder: (_) => EcashAddMintScreen(service: _service),
      ),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final mints = _mints;
    return Column(
      key: const Key('ecash-mint-picker'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Mints', style: AppText.h2),
        SizedBox(height: 6.h),
        Text(
          'Your default mint is used for Add, Send and Withdraw. Tokens you '
          'receive are claimed at the mint that issued them.',
          style: AppText.body,
        ),
        SizedBox(height: 16.h),
        if (mints == null && _error == null) const SabiSkeletonList(count: 3),
        if (mints != null)
          for (final m in mints)
            Padding(
              padding: EdgeInsets.only(bottom: 8.h),
              child: EcashMintRow(
                entry: m,
                service: _service,
                onTap: () => _openDetail(m.mint),
              ),
            ),
        if (_error != null) ...[
          SabiNotice(
            key: const Key('ecash-error'),
            tone: SabiTone.red,
            message: _error!,
          ),
          SizedBox(height: 8.h),
        ],
        SizedBox(height: 8.h),
        SabiSecondaryButton(
          key: const Key('ecash-mint-add-open'),
          label: 'Add mint by URL',
          icon: Iconsax.add,
          onPressed: _add,
        ),
      ],
    );
  }
}

/// One mint in the picker: icon, name, Default pill, URL, status, balance.
class EcashMintRow extends StatelessWidget {
  const EcashMintRow({
    super.key,
    required this.entry,
    required this.service,
    this.onTap,
  });

  final EcashMintBalance entry;
  final EcashService service;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final mint = entry.mint;
    final test = mint.profile.isTestMint;
    return SabiCard(
      key: Key('ecash-mint-${mint.host}'),
      color: AppColors.surfaceElevated,
      radius: AppRadius.nested,
      onTap: onTap,
      padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 12.h),
      child: FutureBuilder<EcashMintInfo>(
        future: service.mintInfo(mint.url),
        builder: (context, snap) {
          final info = snap.data;
          final status =
              snap.connectionState != ConnectionState.done
                  ? EcashMintStatus.checking
                  : snap.hasData
                  ? EcashMintStatus.online
                  : EcashMintStatus.offline;
          return Row(
            children: [
              EcashMintIcon(iconUrl: info?.iconUrl, size: 40.w),
              SizedBox(width: 12.w),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            mint.name.isEmpty ? mint.host : mint.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.title,
                          ),
                        ),
                        if (entry.active) ...[
                          SizedBox(width: 6.w),
                          SabiBadge(
                            key: Key('ecash-mint-default-${mint.host}'),
                            label: 'Default',
                          ),
                        ],
                        if (test) ...[
                          SizedBox(width: 6.w),
                          const SabiBadge(label: 'Test'),
                        ],
                      ],
                    ),
                    SizedBox(height: 2.h),
                    Text(
                      mint.host,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.caption,
                    ),
                    SizedBox(height: 4.h),
                    Row(
                      children: [
                        EcashMintStatusDot(
                          key: Key('ecash-mint-status-${mint.host}'),
                          status: status,
                        ),
                        SizedBox(width: 10.w),
                        Flexible(
                          child: Text(
                            entry.sats == null
                                ? 'Balance unavailable'
                                : '${sabiSats(entry.sats!)}${test ? ' (test)' : ''}',
                            key: Key('ecash-mint-balance-${mint.host}'),
                            style: AppText.caption.copyWith(
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Icon(
                Iconsax.arrow_right_3,
                size: 18.sp,
                color: AppColors.textSecondary,
              ),
            ],
          );
        },
      ),
    );
  }
}

enum EcashMintStatus { checking, online, offline }

/// Small dot and word: Online (green), Offline (red) or Checking.
class EcashMintStatusDot extends StatelessWidget {
  const EcashMintStatusDot({super.key, required this.status});

  final EcashMintStatus status;

  @override
  Widget build(BuildContext context) {
    final (color, label) = switch (status) {
      EcashMintStatus.online => (AppColors.statusSuccess, 'Online'),
      EcashMintStatus.offline => (AppColors.statusDanger, 'Offline'),
      EcashMintStatus.checking => (AppColors.textSecondary, 'Checking'),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7.w,
          height: 7.w,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        SizedBox(width: 5.w),
        Text(label, style: AppText.caption.copyWith(color: color)),
      ],
    );
  }
}

/// The mint's own icon (from `/v1/info`), or a neutral bank icon.
class EcashMintIcon extends StatelessWidget {
  const EcashMintIcon({super.key, required this.iconUrl, required this.size});

  final String? iconUrl;
  final double size;

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        color: AppColors.surfaceCard,
        shape: BoxShape.circle,
      ),
      child: Icon(
        Iconsax.bank,
        size: size * 0.45,
        color: AppColors.textPrimary,
      ),
    );
    final url = iconUrl;
    if (url == null) return fallback;
    return ClipOval(
      child: Image.network(
        url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => fallback,
      ),
    );
  }
}

/// One mint: what it says about itself, its balance and status, and the
/// actions Set as default and Remove mint.
class EcashMintDetailScreen extends StatefulWidget {
  const EcashMintDetailScreen({
    super.key,
    required this.service,
    required this.url,
  });

  final EcashService service;
  final String url;

  @override
  State<EcashMintDetailScreen> createState() => _EcashMintDetailScreenState();
}

class _EcashMintDetailScreenState extends State<EcashMintDetailScreen> {
  EcashMintInfo? _info;
  bool _infoDone = false;
  int? _sats;
  bool _balanceDone = false;
  bool _busy = false;
  String? _error;

  EcashService get _service => widget.service;
  EcashMint? get _mint => _service.mintList.find(widget.url);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool refresh = false}) async {
    try {
      final balances = await _service.mintBalances();
      final mine = balances.where(
        (b) =>
            EcashMintProfile.normalizeUrl(b.mint.url) ==
            EcashMintProfile.normalizeUrl(widget.url),
      );
      if (mounted) {
        setState(() {
          _sats = mine.isEmpty ? null : mine.first.sats;
          _balanceDone = true;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _balanceDone = true);
    }
    try {
      final info = await _service.mintInfo(widget.url, refresh: refresh);
      if (mounted) setState(() => _info = info);
    } catch (_) {
      if (mounted) setState(() => _info = null);
    } finally {
      if (mounted) setState(() => _infoDone = true);
    }
  }

  Future<void> _setDefault() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _service.setActiveMint(widget.url);
      HapticFeedback.lightImpact();
    } catch (e) {
      if (mounted) setState(() => _error = ecashErrorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove() async {
    final mint = _mint;
    if (mint == null) return;
    final sats = _sats;
    if (sats != null && sats > 0) {
      await showSabiBottomSheet<void>(
        context: context,
        builder:
            (ctx) => Column(
              key: const Key('ecash-remove-blocked'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Move your ecash first', style: AppText.h2),
                SizedBox(height: 8.h),
                Text(
                  'You still have ${sabiSats(sats)} at ${mint.host}. Send or '
                  'withdraw it, then you can remove this mint.',
                  style: AppText.body,
                ),
                SizedBox(height: 20.h),
                SabiPrimaryButton(
                  label: 'OK',
                  onPressed: () => Navigator.pop(ctx),
                ),
              ],
            ),
      );
      return;
    }
    final ok = await showSabiConfirmSheet(
      context: context,
      icon: Iconsax.trash,
      title: 'Remove ${mint.name.isEmpty ? mint.host : mint.name}?',
      body:
          sats == null
              ? 'The balance at this mint could not be read. Removing it '
                  'from Sabi does not delete ecash held there; add the mint '
                  'again and restore with your ecash recovery words to get '
                  'it back.'
              : 'It will no longer be used or shown. You can add it again '
                  'later.',
      confirmLabel: 'Remove mint',
    );
    if (!ok || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _service.removeMint(mint.url, confirmed: true);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => _error = ecashErrorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openTerms(String url) async {
    final ok = await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    ).catchError((_) => false);
    if (!ok && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Could not open the link.')));
    }
  }

  void _copyUrl(String url) {
    Clipboard.setData(ClipboardData(text: url));
    HapticFeedback.lightImpact();
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Mint address copied')));
  }

  @override
  Widget build(BuildContext context) {
    final mint = _mint;
    if (mint == null) {
      return _page(context, 'Mint', [
        Text('This mint is no longer in your list.', style: AppText.body),
      ]);
    }
    final info = _info;
    final isDefault = _service.mintList.isDefault(mint.url);
    final status =
        !_infoDone
            ? EcashMintStatus.checking
            : info != null
            ? EcashMintStatus.online
            : EcashMintStatus.offline;
    final name = mint.name.isEmpty ? (info?.name ?? mint.host) : mint.name;

    return _page(context, 'Mint', [
      SabiCard(
        key: const Key('ecash-mint-detail-header'),
        child: Column(
          children: [
            EcashMintIcon(iconUrl: info?.iconUrl, size: 64.w),
            SizedBox(height: 12.h),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: Text(
                    name,
                    textAlign: TextAlign.center,
                    style: AppText.h2,
                  ),
                ),
                if (isDefault) ...[
                  SizedBox(width: 8.w),
                  const SabiBadge(
                    key: Key('ecash-mint-detail-default'),
                    label: 'Default',
                  ),
                ],
              ],
            ),
            SizedBox(height: 10.h),
            Container(
              padding: EdgeInsets.only(left: 14.w),
              decoration: BoxDecoration(
                color: AppColors.surfaceElevated,
                borderRadius: BorderRadius.circular(AppRadius.pill),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      mint.url,
                      key: const Key('ecash-mint-detail-url'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.label.copyWith(
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    key: const Key('ecash-mint-copy-url'),
                    tooltip: 'Copy mint address',
                    onPressed: () => _copyUrl(mint.url),
                    icon: Icon(
                      Iconsax.copy,
                      size: 18.sp,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(height: 14.h),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Balance', style: AppText.caption),
                      SizedBox(height: 2.h),
                      !_balanceDone
                          ? SabiSkeleton(width: 80.w, height: 16.h)
                          : Text(
                            _sats == null ? 'Unavailable' : sabiSats(_sats!),
                            key: const Key('ecash-mint-detail-balance'),
                            style: AppText.title,
                          ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('Connection', style: AppText.caption),
                    SizedBox(height: 4.h),
                    EcashMintStatusDot(
                      key: const Key('ecash-mint-detail-status'),
                      status: status,
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
      if (info != null) ...[
        if (info.description.isNotEmpty ||
            info.descriptionLong.isNotEmpty ||
            info.motd.isNotEmpty) ...[
          SizedBox(height: 20.h),
          const SabiSectionLabel('About'),
          SabiCard(
            key: const Key('ecash-mint-about'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (info.description.isNotEmpty)
                  Text(info.description, style: AppText.body),
                if (info.descriptionLong.isNotEmpty) ...[
                  if (info.description.isNotEmpty) SizedBox(height: 8.h),
                  Text(info.descriptionLong, style: AppText.body),
                ],
                if (info.motd.isNotEmpty) ...[
                  SizedBox(height: 10.h),
                  SabiNotice(
                    icon: Iconsax.message_text,
                    tone: SabiTone.neutral,
                    message: info.motd,
                  ),
                ],
              ],
            ),
          ),
        ],
        SizedBox(height: 20.h),
        const SabiSectionLabel('Supported methods'),
        SabiCard(
          key: const Key('ecash-mint-methods'),
          child: Wrap(
            spacing: 8.w,
            runSpacing: 8.h,
            children: [
              if (info.methods.contains('bolt11'))
                const SabiBadge(label: 'Lightning (BOLT11)'),
              if (info.methods.contains('onchain'))
                const SabiBadge(label: 'On-chain'),
              if (!info.methods.contains('bolt11') &&
                  !info.methods.contains('onchain'))
                Text('None listed for sats', style: AppText.caption),
            ],
          ),
        ),
        if (info.nuts.isNotEmpty) ...[
          SizedBox(height: 20.h),
          const SabiSectionLabel('Capabilities'),
          SabiCard(
            child: Wrap(
              spacing: 6.w,
              runSpacing: 6.h,
              children: [
                for (final n in info.nuts)
                  SabiBadge(key: Key('ecash-nut-${n.number}'), label: n.label),
              ],
            ),
          ),
        ],
        SizedBox(height: 20.h),
        const SabiSectionLabel('Details'),
        SabiSettingsGroup(
          children: [
            for (final (method, value) in info.contacts)
              SabiSettingsRow(
                icon: switch (method.toLowerCase()) {
                  'email' => Iconsax.sms,
                  'nostr' => Iconsax.profile_circle,
                  'twitter' || 'x' => Iconsax.message,
                  _ => Iconsax.call,
                },
                title: _contactLabel(method),
                subtitle: value,
                trailing: const SizedBox.shrink(),
              ),
            SabiSettingsRow(
              icon: Iconsax.code,
              title: 'Software',
              value: info.version.isEmpty ? 'Not given' : info.version,
              trailing: const SizedBox.shrink(),
            ),
            if (info.tosUrl != null)
              SabiSettingsRow(
                key: const Key('ecash-mint-terms'),
                icon: Iconsax.document_text,
                title: 'Terms of service',
                onTap: () => _openTerms(info.tosUrl!),
              ),
          ],
        ),
      ] else if (_infoDone) ...[
        SizedBox(height: 16.h),
        const SabiNotice(
          key: Key('ecash-mint-offline'),
          icon: Iconsax.wifi_square,
          tone: SabiTone.red,
          message:
              'This mint did not answer. Its details will show when it is '
              'back online.',
        ),
      ],
      if (_error != null) ...[
        SizedBox(height: 16.h),
        SabiNotice(
          key: const Key('ecash-error'),
          tone: SabiTone.red,
          message: _error!,
        ),
      ],
      SizedBox(height: 24.h),
      if (!isDefault)
        SabiPrimaryButton(
          key: const Key('ecash-mint-set-default'),
          label: 'Set as default',
          loading: _busy,
          onPressed: _busy ? null : _setDefault,
        )
      else
        Text(
          'This is your default mint. To remove it, set another mint as '
          'default first.',
          key: const Key('ecash-mint-is-default'),
          textAlign: TextAlign.center,
          style: AppText.caption,
        ),
      if (!isDefault) ...[
        SizedBox(height: 8.h),
        Center(
          child: TextButton(
            key: const Key('ecash-mint-remove'),
            onPressed: _busy ? null : _remove,
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            child: Text(
              'Remove mint',
              style: AppText.title.copyWith(color: AppColors.statusDanger),
            ),
          ),
        ),
      ],
    ]);
  }

  static String _contactLabel(String method) => switch (method.toLowerCase()) {
    'email' => 'Email',
    'nostr' => 'Nostr',
    'twitter' => 'X (Twitter)',
    _ => method[0].toUpperCase() + method.substring(1),
  };
}

// ---------------------------------------------------------------------------
// Add a mint: URL -> /v1/info -> confirmation card -> add.
// ---------------------------------------------------------------------------

class EcashAddMintScreen extends StatefulWidget {
  const EcashAddMintScreen({super.key, required this.service, this.initialUrl});

  final EcashService service;

  /// Pre-filled (and checked straight away), e.g. a token's mint.
  final String? initialUrl;

  @override
  State<EcashAddMintScreen> createState() => _EcashAddMintScreenState();
}

class _EcashAddMintScreenState extends State<EcashAddMintScreen> {
  late final TextEditingController _url = TextEditingController(
    text: widget.initialUrl ?? '',
  );
  EcashMintInfo? _info;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if ((widget.initialUrl ?? '').isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _check());
    }
  }

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => _error = ecashErrorMessage(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _check() => _run(() async {
    setState(() => _info = null);
    final info = await widget.service.checkMint(_url.text);
    if (mounted) setState(() => _info = info);
  });

  Future<void> _add() => _run(() async {
    final info = _info!;
    await widget.service.addMint(info);
    // The user approved this mint: with the Sako beta on, cache its keys in
    // the background for the offline check. Never fails or delays the add.
    if (mounted) sakoOnMintAdded(context, info.url);
    if (mounted) Navigator.of(context).pop(true);
  });

  @override
  Widget build(BuildContext context) {
    final info = _info;
    return _page(context, 'Add a mint', [
      const EcashMintRiskNotice(),
      SizedBox(height: 16.h),
      SabiTextField(
        key: const Key('ecash-mint-url'),
        controller: _url,
        hint: 'https://…',
        icon: Iconsax.global,
        keyboardType: TextInputType.url,
        onChanged: (_) {
          if (_info != null) setState(() => _info = null);
        },
        onSubmitted: (_) => _busy ? null : _check(),
      ),
      SizedBox(height: 16.h),
      if (info == null)
        SabiButton(
          key: const Key('ecash-mint-check'),
          label: 'Check mint',
          loading: _busy,
          onPressed: _busy ? null : _check,
        )
      else ...[
        EcashMintInfoCard(info: info),
        SizedBox(height: 12.h),
        if (!info.isSupported)
          SabiNotice(
            key: const Key('ecash-mint-unsupported'),
            tone: SabiTone.red,
            message: info.unsupportedReason!,
          )
        else ...[
          if (!info.supportsRestore) ...[
            const SabiNotice(
              key: Key('ecash-mint-no-restore'),
              tone: SabiTone.yellow,
              icon: Iconsax.info_circle,
              message:
                  'This mint does not list NUT-09 (restore), so your '
                  'recovery words may not bring back ecash held here.',
            ),
            SizedBox(height: 12.h),
          ],
          SabiButton(
            key: const Key('ecash-mint-add'),
            label: 'Add mint',
            loading: _busy,
            onPressed: _busy ? null : _add,
          ),
        ],
      ],
      if (_error != null) ...[
        SizedBox(height: 12.h),
        SabiNotice(
          key: const Key('ecash-error'),
          tone: SabiTone.red,
          message: _error!,
        ),
      ],
    ]);
  }
}

/// What the mint says about itself (NUT-06), for confirming before adding.
class EcashMintInfoCard extends StatelessWidget {
  const EcashMintInfoCard({super.key, required this.info});

  final EcashMintInfo info;

  @override
  Widget build(BuildContext context) {
    final units = info.units.toList()..sort();
    return SabiCard(
      key: const Key('ecash-mint-info'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(info.name, style: AppText.h2),
          SizedBox(height: 2.h),
          Text(info.url, style: AppText.caption),
          if (info.description.isNotEmpty) ...[
            SizedBox(height: 8.h),
            Text(
              info.description,
              key: const Key('ecash-mint-description'),
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: AppText.body,
            ),
          ],
          SizedBox(height: 10.h),
          Text(
            'Version: ${info.version.isEmpty ? 'not given' : info.version}',
            style: AppText.caption,
          ),
          SizedBox(height: 2.h),
          Text(
            'Units: ${units.isEmpty ? 'none' : units.join(', ')}',
            key: const Key('ecash-mint-units'),
            style: AppText.caption,
          ),
          SizedBox(height: 10.h),
          Wrap(
            spacing: 6.w,
            runSpacing: 6.h,
            children: [
              for (final n in info.nuts)
                SabiBadge(
                  key: Key('ecash-nut-${n.number}'),
                  label: n.label,
                  tone: SabiTone.purple,
                ),
            ],
          ),
        ],
      ),
    );
  }
}
