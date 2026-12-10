import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:iconsax/iconsax.dart';
import 'package:share_plus/share_plus.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/theme/app_theme.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi.dart';
import 'package:sabi_wallet/features/cashu/application/ecash_service.dart';
import 'package:sabi_wallet/features/cashu/domain/cashu_wallet.dart';
import 'package:sabi_wallet/features/cashu/presentation/screens/ecash_beta_screen.dart';
import 'package:sabi_wallet/features/cashu/presentation/screens/ecash_mint_screens.dart';
import 'package:sabi_wallet/features/wallet/presentation/screens/qr_scanner_screen.dart';

/// Shared scaffold for the ecash flow pages: top bar, beta label, body.
class _EcashPage extends StatelessWidget {
  const _EcashPage({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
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
                children: [
                  const EcashBetaBanner(),
                  SizedBox(height: 20.h),
                  ...children,
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Runs [action] with a busy flag and turns failures into a user message.
mixin _Busy<T extends StatefulWidget> on State<T> {
  bool busy = false;
  String? error;

  Future<void> run(Future<void> Function() action) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => error = ecashErrorMessage(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  List<Widget> errorNotice() => [
    if (error != null) ...[
      SizedBox(height: 12.h),
      SabiNotice(
        key: const Key('ecash-error'),
        tone: SabiTone.red,
        message: error!,
      ),
    ],
  ];
}

int? _parseSats(String text) {
  final v = int.tryParse(text.replaceAll(',', '').trim());
  return v != null && v > 0 ? v : null;
}

Widget _amountField(TextEditingController c) => SabiTextField(
  key: const Key('ecash-amount'),
  controller: c,
  hint: 'Amount in sats',
  icon: Iconsax.bitcoin_convert,
  suffixText: 'sats',
  keyboardType: TextInputType.number,
  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
);

/// "Done" after a finished flow: back to the ecash home, which reloads.
Widget _doneButton(BuildContext context) => Padding(
  padding: EdgeInsets.only(top: 16.h),
  child: SabiButton(
    key: const Key('ecash-done'),
    label: 'Done',
    onPressed: () => Navigator.of(context).maybePop(),
  ),
);

Future<String?> _scan(BuildContext context) => Navigator.of(
  context,
).push<String>(MaterialPageRoute(builder: (_) => const QRScannerScreen()));

Future<String?> _paste() async =>
    (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim();

// ---------------------------------------------------------------------------
// Mint: on a real mint, pay the mint's invoice from the main Lightning
// wallet; on the test mint, get free test sats (nothing is paid).
// ---------------------------------------------------------------------------

class EcashMintScreen extends StatefulWidget {
  const EcashMintScreen({super.key, required this.service});

  final EcashService service;

  @override
  State<EcashMintScreen> createState() => _EcashMintScreenState();
}

class _EcashMintScreenState extends State<EcashMintScreen>
    with _Busy<EcashMintScreen> {
  final _amount = TextEditingController();
  EcashMintStage? _stage;
  int? _minted;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  bool get _testMint => widget.service.mintProfile.isTestMint;

  String get _stageText => switch (_stage) {
    EcashMintStage.requestingInvoice =>
      _testMint
          ? 'Asking the test mint for free sats…'
          : 'Asking the mint for an invoice…',
    EcashMintStage.payingInvoice => 'Paying from your Lightning wallet…',
    EcashMintStage.waitingForMint =>
      _testMint
          ? 'Waiting for the test mint (a few seconds)…'
          : 'Waiting for the mint to confirm…',
    EcashMintStage.minting => 'Minting your ecash…',
    null => '',
  };

  Future<void> _mint() => run(() async {
    final sats = _parseSats(_amount.text);
    if (sats == null) {
      throw const CashuException(CashuErrorCode.invalidAmount, 'amount');
    }
    final minted = await widget.service.mintFromLightning(
      sats,
      onStage: (s) {
        if (mounted) setState(() => _stage = s);
      },
    );
    if (mounted) setState(() => _minted = minted);
  }).whenComplete(() {
    if (mounted) setState(() => _stage = null);
  });

  @override
  Widget build(BuildContext context) {
    final testMint = _testMint;
    return _EcashPage(
      title: testMint ? 'Get test sats' : 'Add ecash',
      children: [
        if (testMint)
          const SabiNotice(
            key: Key('ecash-test-mint-note'),
            tone: SabiTone.neutral,
            icon: Iconsax.info_circle,
            message:
                'Test sats – the test mint hands out free play sats, '
                'nothing is paid from your wallet.',
          )
        else ...[
          Text(
            'Pays a Lightning invoice from your main Sabi wallet to '
            '${widget.service.mintProfile.host}, which issues the same '
            'amount of ecash.',
            style: AppText.body,
          ),
          SizedBox(height: 12.h),
          const EcashMintRiskNotice(),
        ],
        SizedBox(height: 16.h),
        if (_minted != null) ...[
          SabiNotice(
            key: const Key('ecash-success'),
            tone: SabiTone.green,
            icon: Iconsax.tick_circle,
            message:
                testMint
                    ? 'Added ${sabiSats(_minted!)} of free test ecash.'
                    : 'Added ${sabiSats(_minted!)} of ecash.',
          ),
          _doneButton(context),
        ] else ...[
          _amountField(_amount),
          SizedBox(height: 16.h),
          SabiButton(
            key: const Key('ecash-mint-confirm'),
            label: testMint ? 'Get free test sats' : 'Pay from my wallet',
            icon: testMint ? Iconsax.add : Iconsax.flash_1,
            loading: busy,
            onPressed: busy ? null : _mint,
          ),
          if (_stage != null) ...[
            SizedBox(height: 12.h),
            Text(_stageText, style: AppText.caption),
          ],
        ],
        ...errorNotice(),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Send: create a token to give to someone.
// ---------------------------------------------------------------------------

class EcashSendScreen extends StatefulWidget {
  const EcashSendScreen({super.key, required this.service});

  final EcashService service;

  @override
  State<EcashSendScreen> createState() => _EcashSendScreenState();
}

class _EcashSendScreenState extends State<EcashSendScreen>
    with _Busy<EcashSendScreen> {
  final _amount = TextEditingController();
  String? _token;
  int? _sent;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _create() => run(() async {
    final sats = _parseSats(_amount.text);
    if (sats == null) {
      throw const CashuException(CashuErrorCode.invalidAmount, 'amount');
    }
    final token = await widget.service.createToken(sats);
    if (mounted) {
      setState(() {
        _token = token;
        _sent = sats;
      });
    }
  });

  @override
  Widget build(BuildContext context) {
    final token = _token;
    return _EcashPage(
      title: 'Send ecash',
      children: [
        if (token == null) ...[
          Text(
            'Creates a token. Whoever has the token can claim the sats, so '
            'only share it with the person you are paying.',
            style: AppText.body,
          ),
          SizedBox(height: 16.h),
          _amountField(_amount),
          SizedBox(height: 16.h),
          SabiButton(
            key: const Key('ecash-send-confirm'),
            label: 'Create token',
            loading: busy,
            onPressed: busy ? null : _create,
          ),
        ] else ...[
          SabiNotice(
            tone: SabiTone.orange,
            message:
                'This token is worth ${sabiSats(_sent!)}. Treat it like cash: '
                'anyone with it can claim it.',
          ),
          SizedBox(height: 16.h),
          Center(
            child: SabiQrCard(key: const Key('ecash-token-qr'), data: token),
          ),
          SizedBox(height: 16.h),
          SelectableText(
            token,
            key: const Key('ecash-token-text'),
            maxLines: 3,
            style: AppText.caption,
          ),
          SizedBox(height: 16.h),
          Row(
            children: [
              Expanded(
                child: SabiButton(
                  label: 'Copy',
                  icon: Iconsax.copy,
                  secondary: true,
                  onPressed: () => sabiCopy(context, token, 'Token'),
                ),
              ),
              SizedBox(width: 12.w),
              Expanded(
                child: SabiButton(
                  label: 'Share',
                  icon: Iconsax.share,
                  onPressed:
                      () => SharePlus.instance.share(ShareParams(text: token)),
                ),
              ),
            ],
          ),
          _doneButton(context),
        ],
        ...errorNotice(),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Receive: paste or scan a token and claim it.
// ---------------------------------------------------------------------------

class EcashReceiveScreen extends StatefulWidget {
  const EcashReceiveScreen({super.key, required this.service});

  final EcashService service;

  @override
  State<EcashReceiveScreen> createState() => _EcashReceiveScreenState();
}

class _EcashReceiveScreenState extends State<EcashReceiveScreen>
    with _Busy<EcashReceiveScreen> {
  final _token = TextEditingController();
  TokenInfo? _info;
  int? _received;

  @override
  void dispose() {
    _token.dispose();
    super.dispose();
  }

  Future<void> _inspect(String? text) async {
    if (text == null || text.isEmpty) return;
    _token.text = text;
    await run(() async {
      final info = await widget.service.inspectToken(text);
      if (mounted) setState(() => _info = info);
    });
  }

  Future<void> _redeem() => run(() async {
    final got = await widget.service.redeemToken(_token.text);
    if (mounted) setState(() => _received = got);
  });

  /// Offer to add an unknown token mint (same checks and risk copy as
  /// adding a mint from the list), then check the token again.
  Future<void> _addTokenMint(String mintUrl) async {
    final added = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder:
            (_) => EcashAddMintScreen(
              service: widget.service,
              initialUrl: mintUrl,
            ),
      ),
    );
    if (added == true && mounted) await _inspect(_token.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    return _EcashPage(
      title: 'Receive ecash',
      children: [
        if (_received != null) ...[
          SabiNotice(
            key: const Key('ecash-success'),
            tone: SabiTone.green,
            icon: Iconsax.tick_circle,
            message: 'Received ${sabiSats(_received!)}.',
          ),
          _doneButton(context),
        ] else ...[
          SabiTextField(
            key: const Key('ecash-token-input'),
            controller: _token,
            hint: 'Paste a cashu token',
            maxLines: 4,
            minLines: 2,
            onChanged: (_) => setState(() => _info = null),
            suffix: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SabiFieldButton(
                  icon: Iconsax.clipboard_text,
                  tooltip: 'Paste',
                  onTap: () async => _inspect(await _paste()),
                ),
                SabiFieldButton(
                  icon: Iconsax.scan_barcode,
                  tooltip: 'Scan',
                  onTap: () async => _inspect(await _scan(context)),
                ),
              ],
            ),
          ),
          SizedBox(height: 16.h),
          if (info != null) ...[
            SabiDetailsCard(
              rows: [
                SabiDetail('Amount', sabiSats(info.amountSats)),
                SabiDetail(
                  'Mint',
                  info.mintAllowed ? info.mintUrl : '${info.mintUrl} (unknown)',
                  valueColor: info.mintAllowed ? null : AppColors.accentRed,
                ),
              ],
            ),
            SizedBox(height: 16.h),
          ],
          if (info != null && !info.mintAllowed) ...[
            const SabiNotice(
              key: Key('ecash-token-unknown-mint'),
              tone: SabiTone.red,
              message:
                  'This token is from a mint that is not in your list. '
                  'Its value is unknown and it was not claimed.',
            ),
            SizedBox(height: 12.h),
            SabiButton(
              key: const Key('ecash-add-token-mint'),
              label: 'Add this mint?',
              icon: Iconsax.add,
              secondary: true,
              onPressed: busy ? null : () => _addTokenMint(info.mintUrl),
            ),
          ] else
            SabiButton(
              key: const Key('ecash-receive-confirm'),
              label:
                  info == null
                      ? 'Check token'
                      : 'Claim ${sabiSats(info.amountSats)}',
              loading: busy,
              onPressed:
                  busy
                      ? null
                      : () =>
                          info == null
                              ? _inspect(_token.text.trim())
                              : _redeem(),
            ),
        ],
        ...errorNotice(),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Melt: pay a Lightning invoice with ecash, or withdraw to the main wallet.
// ---------------------------------------------------------------------------

class EcashMeltScreen extends StatefulWidget {
  const EcashMeltScreen({super.key, required this.service});

  final EcashService service;

  @override
  State<EcashMeltScreen> createState() => _EcashMeltScreenState();
}

class _EcashMeltScreenState extends State<EcashMeltScreen>
    with _Busy<EcashMeltScreen> {
  final _invoice = TextEditingController();
  final _amount = TextEditingController();
  int _mode = 0; // 0 = to my Lightning wallet, 1 = pay an invoice
  MeltQuote? _quote;
  MeltResult? _result;

  @override
  void dispose() {
    _invoice.dispose();
    _amount.dispose();
    super.dispose();
  }

  bool get _testMint => widget.service.mintProfile.isTestMint;

  /// Test sats can't go to the real wallet, so the test mint only offers
  /// "Pay invoice".
  int get _effectiveMode => _testMint ? 1 : _mode;

  Future<void> _getQuote() => run(() async {
    String bolt11;
    if (_effectiveMode == 0) {
      final sats = _parseSats(_amount.text);
      if (sats == null) {
        throw const CashuException(CashuErrorCode.invalidAmount, 'amount');
      }
      bolt11 = await widget.service.withdrawInvoice(sats);
    } else {
      bolt11 = _invoice.text.trim();
    }
    final quote = await widget.service.meltQuote(bolt11);
    if (mounted) setState(() => _quote = quote);
  });

  Future<void> _confirm() => run(() async {
    final result = await widget.service.melt(_quote!);
    if (mounted) setState(() => _result = result);
  });

  @override
  Widget build(BuildContext context) {
    final quote = _quote;
    final result = _result;
    final testMint = _testMint;
    return _EcashPage(
      title: testMint ? 'Test withdraw' : 'Withdraw / pay',
      children: [
        if (result != null) ...[
          SabiNotice(
            key: const Key('ecash-success'),
            tone: result.paid ? SabiTone.green : SabiTone.yellow,
            icon: result.paid ? Iconsax.tick_circle : Iconsax.clock,
            message:
                !result.paid
                    ? 'The mint is still paying the invoice. Check your '
                        'balances in a few minutes.'
                    : testMint
                    ? 'Spent ${sabiSats(result.amountSats)} of test ecash '
                        '(fee ${sabiSats(result.feePaidSats)}). No real '
                        'Lightning payment was made.'
                    : 'Paid ${sabiSats(result.amountSats)} '
                        '(fee ${sabiSats(result.feePaidSats)}).',
          ),
          _doneButton(context),
        ] else if (quote != null) ...[
          SabiDetailsCard(
            title: 'Confirm payment',
            rows: [
              SabiDetail('Amount', sabiSats(quote.amountSats)),
              SabiDetail('Max fee', sabiSats(quote.feeReserveSats)),
              SabiDetail(
                'Max total',
                sabiSats(quote.amountSats + quote.feeReserveSats),
              ),
            ],
          ),
          SizedBox(height: 8.h),
          Text(
            'Unused fee reserve comes back as ecash.',
            style: AppText.caption,
          ),
          if (testMint) ...[
            SizedBox(height: 12.h),
            const SabiNotice(
              key: Key('ecash-test-melt-note'),
              tone: SabiTone.yellow,
              icon: Iconsax.info_circle,
              message:
                  'Test mint: no real Lightning payment is made and no real '
                  'sats move.',
            ),
          ],
          SizedBox(height: 16.h),
          SabiButton(
            key: const Key('ecash-melt-confirm'),
            label: testMint ? 'Spend test ecash' : 'Pay with ecash',
            loading: busy,
            onPressed: busy ? null : _confirm,
          ),
          SizedBox(height: 12.h),
          SabiButton(
            key: const Key('ecash-melt-back'),
            label: 'Change',
            secondary: true,
            onPressed: busy ? null : () => setState(() => _quote = null),
          ),
        ] else ...[
          if (testMint)
            const SabiNotice(
              key: Key('ecash-test-withdraw-note'),
              tone: SabiTone.neutral,
              icon: Iconsax.info_circle,
              message:
                  "Test sats can't be withdrawn to real Bitcoin, so "
                  '"To my wallet" is off. You can try paying an invoice: '
                  'the test mint pretends to pay it, no real sats move.',
            )
          else
            SabiSegmented(
              labels: const ['To my wallet', 'Pay invoice'],
              index: _mode,
              onChanged: (i) => setState(() => _mode = i),
            ),
          SizedBox(height: 16.h),
          if (_effectiveMode == 0)
            _amountField(_amount)
          else
            SabiTextField(
              key: const Key('ecash-invoice-input'),
              controller: _invoice,
              hint: 'Paste a Lightning invoice (lnbc…)',
              maxLines: 3,
              minLines: 1,
              suffix: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SabiFieldButton(
                    icon: Iconsax.clipboard_text,
                    tooltip: 'Paste',
                    onTap: () async {
                      final t = await _paste();
                      if (t != null) _invoice.text = t;
                    },
                  ),
                  SabiFieldButton(
                    icon: Iconsax.scan_barcode,
                    tooltip: 'Scan',
                    onTap: () async {
                      final t = await _scan(context);
                      if (t != null) _invoice.text = t;
                    },
                  ),
                ],
              ),
            ),
          SizedBox(height: 16.h),
          SabiButton(
            key: const Key('ecash-melt-quote'),
            label: 'Get quote',
            loading: busy,
            onPressed: busy ? null : _getQuote,
          ),
        ],
        ...errorNotice(),
      ],
    );
  }
}
