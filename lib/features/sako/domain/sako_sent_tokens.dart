import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sabi_wallet/features/cashu/application/ecash_service.dart';
import 'package:sabi_wallet/features/cashu/domain/cashu_wallet.dart';
import 'package:sabi_wallet/features/sako/data/sako_sent_store.dart';
import 'package:sabi_wallet/features/sako/data/sako_spend_check.dart';
import 'package:sabi_wallet/features/sako/domain/sako_dleq.dart';
import 'package:sako/sako.dart';

/// Where a sent token stands, as far as this phone knows.
enum SakoSentStatus {
  /// Sent. The mint may or may not have seen it claimed yet.
  sent,

  /// The mint says its proofs are spent: somebody redeemed it. That is
  /// usually the receiver, but anyone who read the text could have.
  claimed,

  /// The sender took it back into their own wallet.
  reclaimed,
}

/// What the sender sees for one sent token. Holds no token text.
class SakoSentView {
  /// Creates a view.
  const SakoSentView({
    required this.id,
    required this.mintUrl,
    required this.amountSats,
    required this.createdAt,
    required this.status,
    required this.lastState,
    required this.lastCheckedAt,
    this.reclaimedSats,
  });

  /// Short hash id of the token (reveals nothing about it).
  final String id;

  /// Mint the token is for.
  final String mintUrl;

  /// What the token was worth when it was made.
  final int amountSats;

  /// When it was recorded.
  final DateTime createdAt;

  /// See [SakoSentStatus].
  final SakoSentStatus status;

  /// The mint's last answer while [status] is [SakoSentStatus.sent], or null
  /// when it has not been asked. Unknown means "could not ask", not unspent.
  final SakoSpendState? lastState;

  /// When the mint was last asked successfully or not (null: never).
  final DateTime? lastCheckedAt;

  /// Sats that came back when [status] is [SakoSentStatus.reclaimed].
  final int? reclaimedSats;

  /// True when "Take it back" can be offered: still sent and the mint did
  /// not say it is spent. It is a race, so it can still fail.
  bool get canReclaim =>
      status == SakoSentStatus.sent && lastState != SakoSpendState.spent;
}

/// How an attempt to take a token back ended.
enum SakoReclaimOutcome {
  /// The ecash is back in the sender's wallet.
  reclaimed,

  /// Somebody redeemed it first. Nothing to take back.
  alreadyClaimed,

  /// Could not reach the mint or the wallet; the token is kept, try again.
  failed,

  /// No such token, or it was not waiting to be claimed.
  notApplicable,
}

/// Result of [SakoSentLedger.reclaim].
class SakoReclaimResult {
  /// Creates a result.
  const SakoReclaimResult(this.outcome, {this.sats, this.message});

  /// What happened.
  final SakoReclaimOutcome outcome;

  /// Sats back in the wallet for [SakoReclaimOutcome.reclaimed].
  final int? sats;

  /// A user-facing reason for [SakoReclaimOutcome.failed].
  final String? message;
}

class _Rec {
  _Rec({
    required this.id,
    required this.mint,
    required this.amount,
    required this.createdAt,
    required this.ys,
    required this.status,
    this.token,
    this.lastState,
    this.lastCheckedAt,
    this.reclaimedSats,
  });

  final String id;
  final String mint;
  final int amount;
  final DateTime createdAt;
  final List<String> ys;
  SakoSentStatus status;

  /// Kept only while the token can still be taken back.
  String? token;
  SakoSpendState? lastState;
  DateTime? lastCheckedAt;
  int? reclaimedSats;

  Map<String, dynamic> toJson() => {
    'id': id,
    'mint': mint,
    'amount': amount,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'ys': ys,
    'status': status.name,
    'token': token,
    'lastState': lastState?.name,
    'lastCheckedAt': lastCheckedAt?.toUtc().toIso8601String(),
    'reclaimedSats': reclaimedSats,
  };

  static _Rec? fromJson(Object? j) {
    if (j is! Map) return null;
    final status = SakoSentStatus.values.asNameMap()[j['status']];
    final created = DateTime.tryParse('${j['createdAt']}');
    if (j['id'] is! String ||
        j['mint'] is! String ||
        j['amount'] is! int ||
        j['ys'] is! List ||
        status == null ||
        created == null) {
      return null;
    }
    return _Rec(
      id: j['id'] as String,
      mint: j['mint'] as String,
      amount: j['amount'] as int,
      createdAt: created,
      ys: (j['ys'] as List).whereType<String>().toList(),
      status: status,
      token: j['token'] is String ? j['token'] as String : null,
      lastState: SakoSpendState.values.asNameMap()['${j['lastState']}'],
      lastCheckedAt: DateTime.tryParse('${j['lastCheckedAt']}'),
      reclaimedSats:
          j['reclaimedSats'] is int ? j['reclaimedSats'] as int : null,
    );
  }

  SakoSentView view() => SakoSentView(
    id: id,
    mintUrl: mint,
    amountSats: amount,
    createdAt: createdAt,
    status: status,
    lastState: lastState,
    lastCheckedAt: lastCheckedAt,
    reclaimedSats: reclaimedSats,
  );
}

/// The sender's record of tokens sent by SMS: which are still unclaimed,
/// which the mint says were claimed, and which were taken back.
///
/// "Claimed" here means the mint reports the proofs as spent (NUT-07). It
/// cannot tell who spent them. Taking a token back is the same swap any
/// receiver would do, so it is a race: whoever redeems first wins, and a
/// reclaim made after the receiver claimed fails.
///
/// The token text is kept (in the platform keystore) only while it can
/// still be taken back, and dropped once it is claimed or taken back.
class SakoSentLedger {
  /// Creates the ledger.
  SakoSentLedger({
    required SakoSentStore store,
    required Future<EcashService> Function() ecashService,
    SakoSpendCheck? spendCheck,
    DateTime Function()? now,
    this.maxRecords = 50,
  }) : _store = store,
       _service = ecashService,
       _spend = spendCheck,
       _now = now ?? DateTime.now;

  final SakoSentStore _store;
  final Future<EcashService> Function() _service;
  final SakoSpendCheck? _spend;
  final DateTime Function() _now;

  /// Most records kept; finished ones (claimed or taken back) go first.
  final int maxRecords;

  /// True when the mint can be asked.
  bool get canCheck => _spend != null;

  /// Read-modify-write steps run one at a time, so a list check that is
  /// still waiting on the mint can never overwrite a reclaim (or a new
  /// record) saved in the meantime.
  Future<void>? _tail;

  Future<T> _locked<T>(Future<T> Function() fn) {
    final done = Completer<T>();
    final before = _tail;
    _tail = done.future.then((_) {}, onError: (_) {});
    Future<void> run() async {
      try {
        done.complete(await fn());
      } catch (e, st) {
        done.completeError(e, st);
      }
    }

    if (before == null) {
      unawaited(run());
    } else {
      unawaited(before.then((_) => run()));
    }
    return done.future;
  }

  /// Stable id of a token.
  static String idOf(String token) =>
      sha256.convert(utf8.encode(token.trim())).toString().substring(0, 16);

  Future<List<_Rec>> _load() async {
    final raw = await _store.read();
    if (raw == null || raw.isEmpty) return [];
    try {
      final d = jsonDecode(raw);
      if (d is! List) return [];
      return [
        for (final e in d)
          if (_Rec.fromJson(e) case final r?) r,
      ];
    } catch (_) {
      return [];
    }
  }

  Future<void> _save(List<_Rec> all) async {
    if (all.length > maxRecords) {
      final finished = all.where((r) => r.status != SakoSentStatus.sent);
      final drop =
          finished.toList()..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      var over = all.length - maxRecords;
      for (final r in drop) {
        if (over-- <= 0) break;
        all.remove(r);
      }
    }
    await _store.write(
      all.isEmpty ? null : jsonEncode([for (final r in all) r.toJson()]),
    );
  }

  /// Remembers a token that was just made to be sent. Null when [token] is
  /// not a readable V4 token (nothing is stored).
  Future<SakoSentView?> record(String token) => _locked(() async {
    final view = parseCashuToken(token.trim());
    if (view == null || view.proofs.isEmpty) return null;
    final id = idOf(token);
    final all = await _load();
    final existing = all.where((r) => r.id == id);
    if (existing.isNotEmpty) return existing.first.view();
    final rec = _Rec(
      id: id,
      mint: view.mint,
      amount: view.proofs.fold(0, (a, p) => a + p.amount),
      createdAt: _now(),
      ys: [for (final p in view.proofs) SakoDleqVerifier.yHex(p.secret)],
      status: SakoSentStatus.sent,
      token: token.trim(),
    );
    all.add(rec);
    await _save(all);
    return rec.view();
  });

  /// All records, newest first. No token text.
  Future<List<SakoSentView>> list() async {
    final all =
        await _load()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return [for (final r in all) r.view()];
  }

  /// Asks the mint about every token still waiting ([SakoSentStatus.sent]).
  /// A token the mint reports spent becomes [SakoSentStatus.claimed] and its
  /// text is dropped. An unreachable mint changes nothing but "last checked".
  Future<List<SakoSentView>> refresh() async {
    final spend = _spend;
    if (spend == null) return list();
    // Ask the mint without holding the lock (it can be slow), then apply the
    // answers to whatever the list looks like now.
    final waiting = [
      for (final r in await _load())
        if (r.status == SakoSentStatus.sent) (r.id, r.mint, r.ys),
    ];
    final answers = <String, SakoSpendSummary?>{};
    for (final (id, mint, ys) in waiting) {
      answers[id] = await spend.checkYs(mint, ys);
    }
    await _locked(() async {
      final all = await _load();
      var changed = false;
      for (final r in all) {
        if (r.status != SakoSentStatus.sent || !answers.containsKey(r.id)) {
          continue; // taken back or claimed meanwhile, or not asked
        }
        final s = answers[r.id];
        r.lastCheckedAt = _now();
        r.lastState = s?.overall ?? SakoSpendState.unknown;
        if (s != null && s.overall == SakoSpendState.spent) {
          r.status = SakoSentStatus.claimed;
          r.token = null;
        }
        changed = true;
      }
      if (changed) await _save(all);
    });
    return list();
  }

  /// Tries to take token [id] back into the wallet: asks the mint first
  /// (best effort), then redeems it into the sender's own wallet through the
  /// existing ecash service. Whoever redeems first wins.
  Future<SakoReclaimResult> reclaim(String id) => _locked(() async {
    final all = await _load();
    final rec = all.where((r) => r.id == id).firstOrNull;
    if (rec == null || rec.status != SakoSentStatus.sent || rec.token == null) {
      return const SakoReclaimResult(SakoReclaimOutcome.notApplicable);
    }
    final s = await _spend?.checkYs(rec.mint, rec.ys);
    if (s != null) {
      rec.lastCheckedAt = _now();
      rec.lastState = s.overall;
      if (s.overall == SakoSpendState.spent) {
        rec.status = SakoSentStatus.claimed;
        rec.token = null;
        await _save(all);
        return const SakoReclaimResult(SakoReclaimOutcome.alreadyClaimed);
      }
    }
    try {
      final sats = await (await _service()).redeemToken(rec.token!);
      rec.status = SakoSentStatus.reclaimed;
      rec.reclaimedSats = sats;
      rec.token = null;
      await _save(all);
      return SakoReclaimResult(SakoReclaimOutcome.reclaimed, sats: sats);
    } on CashuException catch (e) {
      if (e.code == CashuErrorCode.tokenAlreadySpent) {
        rec.status = SakoSentStatus.claimed;
        rec.lastState = SakoSpendState.spent;
        rec.token = null;
        await _save(all);
        return const SakoReclaimResult(SakoReclaimOutcome.alreadyClaimed);
      }
      await _save(all);
      return SakoReclaimResult(
        SakoReclaimOutcome.failed,
        message: ecashErrorMessage(e),
      );
    } catch (e) {
      await _save(all);
      return SakoReclaimResult(
        SakoReclaimOutcome.failed,
        message: ecashErrorMessage(e),
      );
    }
  });

  /// Removes one record (and its token text, if still held).
  Future<void> remove(String id) => _locked(() async {
    final all = await _load();
    all.removeWhere((r) => r.id == id);
    await _save(all);
  });
}
