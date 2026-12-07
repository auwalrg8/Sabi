import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:iconsax/iconsax.dart';
import 'package:sabi_wallet/core/constants/colors.dart';
import 'package:sabi_wallet/core/services/secure_storage_service.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_payment.dart';
import 'package:sabi_wallet/core/widgets/sabi/sabi_pin_pad.dart';
import 'package:sabi_wallet/features/home/providers/suggestions_provider.dart';

enum PinChangeStep { enterCurrent, enterNew, confirmNew }

/// True for PINs that are easy to guess: one repeated digit (1111) or a
/// straight run up or down (1234, 9876).
bool isWeakPin(String pin) {
  if (pin.length < 2) return false;
  final d = pin.codeUnits;
  bool all(int step) {
    for (var i = 1; i < d.length; i++) {
      if (d[i] - d[i - 1] != step) return false;
    }
    return true;
  }

  return all(0) || all(1) || all(-1);
}

/// Creates the app PIN ([isCreate]) or changes it after checking the
/// current one. Pops `true` once a PIN is saved.
class ChangePinScreen extends ConsumerStatefulWidget {
  const ChangePinScreen({super.key, this.isCreate = false});

  final bool isCreate;

  @override
  ConsumerState<ChangePinScreen> createState() => _ChangePinScreenState();
}

class _ChangePinScreenState extends ConsumerState<ChangePinScreen> {
  late PinChangeStep _step;
  String _input = '';
  String _newPin = '';
  String? _error;
  bool _busy = false;
  bool _locked = false;
  Timer? _lockTimer;

  SecureStorageService get _storage => ref.read(secureStorageServiceProvider);

  @override
  void initState() {
    super.initState();
    _step =
        widget.isCreate ? PinChangeStep.enterNew : PinChangeStep.enterCurrent;
    if (!widget.isCreate) _checkLock();
  }

  @override
  void dispose() {
    _lockTimer?.cancel();
    super.dispose();
  }

  Future<void> _checkLock() async {
    final left = await _storage.pinLockRemaining();
    if (left != null && mounted) _startLock(left);
  }

  String get _title => switch (_step) {
    PinChangeStep.enterCurrent => 'Enter current PIN',
    PinChangeStep.enterNew =>
      widget.isCreate ? 'Create your PIN' : 'Choose a new PIN',
    PinChangeStep.confirmNew => 'Confirm your PIN',
  };

  String get _subtitle => switch (_step) {
    PinChangeStep.enterCurrent => 'Enter the 4-digit PIN you use now',
    PinChangeStep.enterNew =>
      'You\'ll use it to unlock Sabi and approve bigger payments',
    PinChangeStep.confirmNew => 'Enter the same 4 digits again',
  };

  void _onDigit(String digit) {
    if (_busy || _locked || _input.length >= sabiPinLength) return;
    setState(() {
      _error = null;
      _input += digit;
    });
    if (_input.length == sabiPinLength) _onComplete();
  }

  void _onDelete() {
    if (_input.isEmpty) return;
    setState(() => _input = _input.substring(0, _input.length - 1));
  }

  Future<void> _onComplete() async {
    final pin = _input;
    switch (_step) {
      case PinChangeStep.enterCurrent:
        setState(() => _busy = true);
        final result = await _storage.attemptPin(pin);
        if (!mounted) return;
        if (result.ok) {
          setState(() {
            _busy = false;
            _input = '';
            _step = PinChangeStep.enterNew;
          });
        } else {
          _fail(result.message);
          if (result.lockedFor != null) _startLock(result.lockedFor!);
        }
      case PinChangeStep.enterNew:
        if (isWeakPin(pin)) {
          _fail('That PIN is too easy to guess. Try another');
          return;
        }
        setState(() {
          _newPin = pin;
          _input = '';
          _step = PinChangeStep.confirmNew;
        });
      case PinChangeStep.confirmNew:
        if (pin != _newPin) {
          // Start over: the user may not remember which PIN they meant.
          _fail('PINs didn\'t match. Choose your PIN again');
          setState(() {
            _newPin = '';
            _step = PinChangeStep.enterNew;
          });
          return;
        }
        await _save(pin);
    }
  }

  void _fail(String message) {
    HapticFeedback.heavyImpact();
    setState(() {
      _busy = false;
      _input = '';
      _error = message;
    });
  }

  void _startLock(Duration lockedFor) {
    _lockTimer?.cancel();
    final until = DateTime.now().add(lockedFor);
    void tick() {
      final left = until.difference(DateTime.now());
      setState(() {
        _locked = left > Duration.zero;
        _error =
            _locked
                ? 'Too many wrong PINs. ${PinAttempt.waitText(left)}'
                : null;
      });
      if (!_locked) _lockTimer?.cancel();
    }

    tick();
    _lockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) tick();
    });
  }

  Future<void> _save(String pin) async {
    setState(() => _busy = true);
    await _storage.savePinCode(pin);
    await _storage.resetPinAttempts();
    ref.read(suggestionsProvider.notifier).markCompleted(SuggestionType.pin);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AppColors.accentGreen,
        content: Text(
          widget.isCreate ? 'PIN created' : 'PIN changed',
          style: const TextStyle(color: AppColors.onPrimary),
        ),
      ),
    );
    // Every caller pushes this screen on top of Home or Settings, so going
    // back returns there (pushing a new Home would stack a second one).
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            SabiTopBar(title: widget.isCreate ? 'Create PIN' : 'Change PIN'),
            Expanded(
              child: SabiPinEntry(
                key: ValueKey(_step),
                icon:
                    _step == PinChangeStep.enterCurrent
                        ? Iconsax.lock_1
                        : Iconsax.key,
                title: _title,
                subtitle: _subtitle,
                entered: _input.length,
                error: _error,
                enabled: !_busy && !_locked,
                onDigit: _onDigit,
                onDelete: _onDelete,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
