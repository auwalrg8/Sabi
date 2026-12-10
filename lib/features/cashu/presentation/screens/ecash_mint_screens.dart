import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/cashu/application/ecash_service.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mint_info.dart';
import 'package:sabi_wallet/features/cashu/domain/ecash_mints.dart';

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
    tone: SabiTone.orange,
    message: ecashMintRiskCopy,
  );
}

Widget _page(BuildContext context, String title, List<Widget> children) =>
    Scaffold(
      backgroundColor: AppColors.background,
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
// Mint list: choose the active mint, add, remove.
// ---------------------------------------------------------------------------

class EcashMintsScreen extends StatefulWidget {
  const EcashMintsScreen({super.key, required this.service});

  final EcashService service;

  @override
  State<EcashMintsScreen> createState() => _EcashMintsScreenState();
}

class _EcashMintsScreenState extends State<EcashMintsScreen> {
  List<EcashMintBalance>? _mints;
  String? _error;
  bool _busy = false;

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

  Future<void> _guard(Future<void> Function() action) async {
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
      await _load();
    }
  }

  Future<void> _activate(EcashMint mint) =>
      _guard(() => _service.setActiveMint(mint.url));

  Future<void> _remove(EcashMintBalance m) async {
    final sats = m.sats;
    var confirmed = false;
    if (sats == null || sats > 0) {
      confirmed =
          await showDialog<bool>(
            context: context,
            builder:
                (ctx) => AlertDialog(
                  key: const Key('ecash-remove-mint-dialog'),
                  backgroundColor: AppColors.surface,
                  title: Text('Remove ${m.mint.host}?', style: AppText.h2),
                  content: Text(
                    '${sats == null ? 'The balance at this mint could not be read.' : 'You still have ${sabiSats(sats)} at this mint.'} '
                    'Removing it from Sabi does not move or delete that ecash: '
                    'it stays with the mint. To get it back, add the mint '
                    'again and restore with your ecash recovery words.',
                    style: AppText.body,
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Cancel'),
                    ),
                    TextButton(
                      key: const Key('ecash-remove-mint-confirm'),
                      onPressed: () => Navigator.pop(ctx, true),
                      child: Text(
                        'Remove anyway',
                        style: TextStyle(color: AppColors.accentRed),
                      ),
                    ),
                  ],
                ),
          ) ??
          false;
      if (!confirmed) return;
    }
    await _guard(() => _service.removeMint(m.mint.url, confirmed: confirmed));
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
    return _page(context, 'Mints', [
      Text(
        'The active mint is used for Add, Send and Withdraw. Tokens you '
        'receive are claimed at the mint that issued them.',
        style: AppText.body,
      ),
      SizedBox(height: 16.h),
      if (mints == null && _error == null)
        const Center(
          child: CircularProgressIndicator(color: AppColors.primary),
        ),
      if (mints != null)
        for (final m in mints)
          Padding(
            padding: EdgeInsets.only(bottom: 10.h),
            child: _MintRow(
              entry: m,
              onTap: _busy || m.active ? null : () => _activate(m.mint),
              onRemove:
                  _busy || m.mint.url == EcashMintList.defaultMintUrl
                      ? null
                      : () => _remove(m),
            ),
          ),
      if (_error != null) ...[
        SizedBox(height: 8.h),
        SabiNotice(
          key: const Key('ecash-error'),
          tone: SabiTone.red,
          message: _error!,
        ),
      ],
      SizedBox(height: 12.h),
      SabiButton(
        key: const Key('ecash-mint-add-open'),
        label: 'Add a mint',
        icon: Iconsax.add,
        secondary: true,
        onPressed: _busy ? null : _add,
      ),
    ]);
  }
}

class _MintRow extends StatelessWidget {
  const _MintRow({required this.entry, this.onTap, this.onRemove});

  final EcashMintBalance entry;
  final VoidCallback? onTap;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final mint = entry.mint;
    final test = mint.profile.isTestMint;
    return SabiCard(
      key: Key('ecash-mint-${mint.host}'),
      onTap: onTap,
      padding: EdgeInsets.symmetric(horizontal: 14.w, vertical: 12.h),
      borderColor:
          entry.active ? AppColors.primary.withValues(alpha: 0.6) : null,
      child: Row(
        children: [
          SabiToneIcon(
            icon: entry.active ? Iconsax.tick_circle : Iconsax.bank,
            tone: entry.active ? SabiTone.green : SabiTone.purple,
          ),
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
                      const SabiBadge(label: 'Active', tone: SabiTone.green),
                    ],
                    if (test) ...[
                      SizedBox(width: 6.w),
                      const SabiBadge(label: 'Test', tone: SabiTone.yellow),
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
                SizedBox(height: 2.h),
                Text(
                  entry.sats == null
                      ? 'Balance unavailable'
                      : '${sabiSats(entry.sats!)}${test ? ' (test sats)' : ''}',
                  key: Key('ecash-mint-balance-${mint.host}'),
                  style: AppText.caption,
                ),
              ],
            ),
          ),
          if (onRemove != null)
            IconButton(
              key: Key('ecash-mint-remove-${mint.host}'),
              tooltip: 'Remove mint',
              icon: Icon(
                Iconsax.trash,
                size: 20.sp,
                color: AppColors.textMuted,
              ),
              onPressed: onRemove,
            ),
        ],
      ),
    );
  }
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
    await widget.service.addMint(_info!);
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
