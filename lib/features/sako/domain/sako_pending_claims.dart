import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sabi_wallet/features/cashu/application/ecash_service.dart';
import 'package:sabi_wallet/features/cashu/domain/cashu_wallet.dart';
import 'package:sabi_wallet/features/sako/data/sako_pending_claim_store.dart';
import 'package:sabi_wallet/features/sako/domain/sako_dleq.dart';
import 'package:sabi_wallet/features/sako/domain/sako_seen_tokens.dart';

/// Why a saved token has not been claimed yet.
enum SakoPendingStatus {
  /// Waiting for a connection or for the mint to answer; retried by itself.
  waiting,

  /// The token's mint is not in the user's list. Not claimed, not retried
  /// until the user adds the mint (checked on every run).
  needsMint,

  /// Over the ecash beta cap. Retried slowly; may need the user to spend.
  blocked,

  /// The token is unreadable, or its proofs failed the offline check. Never
  /// retried; the user can delete it.
  rejected,
}

/// A token saved on this phone until it can be claimed. Holds the token:
/// a bearer secret. Never log or print it.
class SakoPendingClaim {
  const SakoPendingClaim({
    required this.id,
    required this.token,
    required this.receivedAt,
    this.amountSats,
    this.mintUrl,
    this.status = SakoPendingStatus.waiting,
    this.attempts = 0,
    this.lastAttemptAt,
    this.nextAttemptAt,
    this.lastError,
  });

  final String id;
  final String token;
  final DateTime receivedAt;
  final int? amountSats;
  final String? mintUrl;
  final SakoPendingStatus status;
  final int attempts;
  final DateTime? lastAttemptAt;
  final DateTime? nextAttemptAt;
  final String? lastError;

  SakoPendingClaim copyWith({
    SakoPendingStatus? status,
    int? attempts,
    DateTime? lastAttemptAt,
    DateTime? nextAttemptAt,
    bool clearNext = false,
    String? lastError,
    int? amountSats,
    String? mintUrl,
  }) => SakoPendingClaim(
    id: id,
    token: token,
    receivedAt: receivedAt,
    amountSats: amountSats ?? this.amountSats,
    mintUrl: mintUrl ?? this.mintUrl,
    status: status ?? this.status,
    attempts: attempts ?? this.attempts,
    lastAttemptAt: lastAttemptAt ?? this.lastAttemptAt,
    nextAttemptAt: clearNext ? null : nextAttemptAt ?? this.nextAttemptAt,
    lastError: lastError ?? this.lastError,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'token': token,
    'receivedAt': receivedAt.toUtc().toIso8601String(),
    if (amountSats != null) 'amountSats': amountSats,
    if (mintUrl != null) 'mintUrl': mintUrl,
    'status': status.name,
    'attempts': attempts,
    if (lastAttemptAt != null)
      'lastAttemptAt': lastAttemptAt!.toUtc().toIso8601String(),
    if (nextAttemptAt != null)
      'nextAttemptAt': nextAttemptAt!.toUtc().toIso8601String(),
    if (lastError != null) 'lastError': lastError,
  };

  static SakoPendingClaim? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'];
    final token = j['token'];
    final at = DateTime.tryParse('${j['receivedAt']}');
    if (id is! String || token is! String || at == null) return null;
    return SakoPendingClaim(
      id: id,
      token: token,
      receivedAt: at,
      amountSats: j['amountSats'] is int ? j['amountSats'] as int : null,
      mintUrl: j['mintUrl'] as String?,
      status: SakoPendingStatus.values.firstWhere(
        (s) => s.name == j['status'],
        orElse: () => SakoPendingStatus.waiting,
      ),
      attempts: j['attempts'] is int ? j['attempts'] as int : 0,
      lastAttemptAt: DateTime.tryParse('${j['lastAttemptAt']}'),
      nextAttemptAt: DateTime.tryParse('${j['nextAttemptAt']}'),
      lastError: j['lastError'] as String?,
    );
  }

  /// What the UI may see: no token text.
  SakoPendingView get view => SakoPendingView(
    id: id,
    receivedAt: receivedAt,
    amountSats: amountSats,
    mintUrl: mintUrl,
    status: status,
    attempts: attempts,
    nextAttemptAt: nextAttemptAt,
    lastError: lastError,
  );
}

/// A saved claim without its token, for lists in the UI.
class SakoPendingView {
  const SakoPendingView({
    required this.id,
    required this.receivedAt,
    required this.status,
    required this.attempts,
    this.amountSats,
    this.mintUrl,
    this.nextAttemptAt,
    this.lastError,
  });

  final String id;
  final DateTime receivedAt;
  final int? amountSats;
  final String? mintUrl;
  final SakoPendingStatus status;
  final int attempts;
  final DateTime? nextAttemptAt;
  final String? lastError;
}

/// What one auto-claim run did.
class SakoAutoClaimSummary {
  const SakoAutoClaimSummary({
    this.attempted = 0,
    this.claimed = 0,
    this.claimedSats = 0,
    this.alreadySpent = 0,
    this.stillPending = 0,
  });

  final int attempted;
  final int claimed;
  final int claimedSats;
  final int alreadySpent;
  final int stillPending;
}

/// "Pending until online": keeps complete tokens (encrypted at rest) that
/// could not be claimed, and claims them when the mint is reachable.
///
/// Claiming always goes through the existing `EcashService.redeemToken`, so
/// the mint allow-list and the beta cap apply exactly as for a tap. Retries
/// back off (30 s, 1 min, 2 min ... at most 1 h).
class SakoPendingClaimer {
  SakoPendingClaimer({
    required SakoPendingClaimStore store,
    required Future<EcashService> Function() ecashService,
    SakoDleqVerifier? dleq,
    SakoSeenTokens? seen,
    DateTime Function()? now,
  }) : _store = store,
       _service = ecashService,
       _dleq = dleq,
       _seen = seen,
       _now = now ?? DateTime.now;

  final SakoPendingClaimStore _store;
  final Future<EcashService> Function() _service;
  final SakoDleqVerifier? _dleq;
  final SakoSeenTokens? _seen;
  final DateTime Function() _now;

  bool _running = false;

  /// Stable id of a token (hash; reveals nothing about it).
  static String idOf(String token) =>
      sha256.convert(utf8.encode(token.trim())).toString().substring(0, 16);

  /// Backoff after [attempts] failures.
  static Duration backoff(int attempts) {
    final secs = 30 * (1 << (attempts.clamp(1, 8) - 1));
    return Duration(seconds: secs > 3600 ? 3600 : secs);
  }

  Future<List<SakoPendingClaim>> _load() async {
    final raw = await _store.read();
    if (raw == null || raw.isEmpty) return [];
    try {
      final d = jsonDecode(raw);
      if (d is! List) return [];
      return [
        for (final e in d)
          if (SakoPendingClaim.fromJson(e) case final c?) c,
      ];
    } catch (_) {
      return [];
    }
  }

  Future<void> _save(List<SakoPendingClaim> list) => _store.write(
    list.isEmpty ? null : jsonEncode([for (final c in list) c.toJson()]),
  );

  /// Saves [token] until it can be claimed. Same token twice: one entry.
  Future<SakoPendingView> add(
    String token, {
    int? amountSats,
    String? mintUrl,
    String? note,
    SakoPendingStatus status = SakoPendingStatus.waiting,
  }) async {
    final list = await _load();
    final id = idOf(token);
    final existing = list.where((c) => c.id == id);
    if (existing.isNotEmpty) return existing.first.view;
    final claim = SakoPendingClaim(
      id: id,
      token: token.trim(),
      receivedAt: _now(),
      amountSats: amountSats,
      mintUrl: mintUrl,
      lastError: note,
      status: status,
    );
    await _save([...list, claim]);
    return claim.view;
  }

  Future<List<SakoPendingView>> list() async => [
    for (final c in await _load()) c.view,
  ];

  /// Deletes a saved claim (the user gives up on it, or it was claimed).
  Future<void> remove(String id) async {
    final list = await _load();
    await _save([
      for (final c in list)
        if (c.id != id) c,
    ]);
  }

  /// Tries every saved claim that is due ([force]: all except rejected).
  /// Safe to call often; overlapping calls return an empty summary.
  Future<SakoAutoClaimSummary> runOnce({bool force = false}) async {
    if (_running) return const SakoAutoClaimSummary();
    _running = true;
    try {
      return await _run(force);
    } finally {
      _running = false;
    }
  }

  Future<SakoAutoClaimSummary> _run(bool force) async {
    var list = await _load();
    if (list.isEmpty) return const SakoAutoClaimSummary();
    final now = _now();
    var attempted = 0, claimed = 0, sats = 0, spent = 0;
    final out = <SakoPendingClaim>[];
    for (final c in list) {
      final due =
          c.status != SakoPendingStatus.rejected &&
          (force || c.nextAttemptAt == null || !c.nextAttemptAt!.isAfter(now));
      if (!due) {
        out.add(c);
        continue;
      }
      attempted++;
      final result = await _tryOne(c);
      switch (result.outcome) {
        case _Outcome.claimed:
          claimed++;
          sats += result.sats ?? 0;
        case _Outcome.spent:
          spent++;
        case _Outcome.keep:
          out.add(result.claim!);
      }
    }
    await _save(out);
    return SakoAutoClaimSummary(
      attempted: attempted,
      claimed: claimed,
      claimedSats: sats,
      alreadySpent: spent,
      stillPending: out.length,
    );
  }

  Future<_Result> _tryOne(SakoPendingClaim c) async {
    final now = _now();
    SakoPendingClaim keep(
      SakoPendingStatus status,
      String error, {
      Duration? retryIn,
    }) =>
        _Result.keep(
          c.copyWith(
            status: status,
            attempts: c.attempts + 1,
            lastAttemptAt: now,
            nextAttemptAt: retryIn == null ? null : now.add(retryIn),
            clearNext: retryIn == null,
            lastError: error,
          ),
        ).claim!;
    try {
      final svc = await _service();
      final info = await svc.inspectToken(c.token);
      if (!info.mintAllowed) {
        return _Result.keep(
          keep(
            SakoPendingStatus.needsMint,
            'The mint is not in your list. Add it to claim this token.',
          ),
        );
      }
      final dleq = _dleq;
      if (dleq != null) {
        final v = await dleq.verifyToken(c.token);
        if (v.blocksClaim) {
          return _Result.keep(
            keep(
              SakoPendingStatus.rejected,
              'Failed the offline signature check. Not claimed.',
            ),
          );
        }
      }
      final got = await svc.redeemToken(c.token);
      await _seen?.markClaimed(c.token);
      return _Result.claimed(got);
    } on CashuException catch (e) {
      switch (e.code) {
        case CashuErrorCode.tokenAlreadySpent:
          return const _Result.spent();
        case CashuErrorCode.invalidToken:
          return _Result.keep(
            keep(SakoPendingStatus.rejected, 'This token is not valid.'),
          );
        case CashuErrorCode.mintNotAllowed:
          return _Result.keep(
            keep(SakoPendingStatus.needsMint, ecashErrorMessage(e)),
          );
        case CashuErrorCode.balanceCapExceeded:
          return _Result.keep(
            keep(
              SakoPendingStatus.blocked,
              ecashErrorMessage(e),
              retryIn: const Duration(hours: 1),
            ),
          );
        default:
          return _Result.keep(
            keep(
              SakoPendingStatus.waiting,
              ecashErrorMessage(e),
              retryIn: backoff(c.attempts + 1),
            ),
          );
      }
    } catch (e) {
      return _Result.keep(
        keep(
          SakoPendingStatus.waiting,
          ecashErrorMessage(e),
          retryIn: backoff(c.attempts + 1),
        ),
      );
    }
  }
}

enum _Outcome { claimed, spent, keep }

class _Result {
  const _Result._(this.outcome, {this.claim, this.sats});
  const _Result.spent() : this._(_Outcome.spent);
  _Result.claimed(int sats) : this._(_Outcome.claimed, sats: sats);
  _Result.keep(SakoPendingClaim c) : this._(_Outcome.keep, claim: c);

  final _Outcome outcome;
  final SakoPendingClaim? claim;
  final int? sats;
}
