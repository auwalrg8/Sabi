/// NUT-18 payment requests (`creqA...`): a small parser used to find the
/// receiver's lock key and an `sms` transport. See docs/SAKO_NUT_DRAFT.md.
///
/// A request holds no secret (it is what a receiver shares publicly), but
/// the lock key is still treated carefully: nothing here logs.
library;

import 'dart:typed_data';

import 'base64url.dart';
import 'cbor.dart';

/// A transport entry of a payment request (NUT-18 `t`).
final class PaymentTransport {
  /// Creates a transport.
  const PaymentTransport({required this.type, required this.target});

  /// Transport type, e.g. `nostr`, `post` or (draft) `sms`.
  final String type;

  /// Where to deliver: a nprofile, a URL, or (sms draft) a phone number.
  final String target;
}

/// A parsed NUT-18 payment request.
final class SakoPaymentRequest {
  /// Creates a request.
  const SakoPaymentRequest({
    this.id,
    this.amount,
    this.unit,
    this.singleUse,
    this.mints = const [],
    this.description,
    this.transports = const [],
    this.lockKind,
    this.lockData,
  });

  /// Request id (`i`).
  final String? id;

  /// Requested amount (`a`), in [unit].
  final int? amount;

  /// Unit (`u`), e.g. `sat`.
  final String? unit;

  /// Single use (`s`).
  final bool? singleUse;

  /// Mints the receiver accepts (`m`).
  final List<String> mints;

  /// Description (`d`).
  final String? description;

  /// Delivery transports (`t`).
  final List<PaymentTransport> transports;

  /// NUT-10 kind (`nut10.k`), e.g. `P2PK`.
  final String? lockKind;

  /// NUT-10 data (`nut10.d`): for `P2PK`, the receiver's public key (hex).
  final String? lockData;

  static final RegExp _pubkey = RegExp(r'^0[23][0-9a-fA-F]{64}$');

  /// The receiver's P2PK lock key (compressed secp256k1, hex), if the
  /// request asks for a P2PK-locked token with a plain key.
  String? get p2pkPubkey =>
      lockKind == 'P2PK' && lockData != null && _pubkey.hasMatch(lockData!)
          ? lockData!.toLowerCase()
          : null;

  /// The first `sms` transport, if any (draft transport type).
  PaymentTransport? get smsTransport {
    for (final t in transports) {
      if (t.type == 'sms') return t;
    }
    return null;
  }

  /// Parses a `creqA...` string. Returns null when it is not a readable
  /// NUT-18 request.
  static SakoPaymentRequest? tryParse(String text) {
    final s = text.trim();
    if (!s.startsWith('creqA')) return null;
    final bytes = decodeBase64Url(s.substring(5));
    if (bytes == null) return null;
    final Cbor decoded;
    try {
      decoded = decodeCbor(bytes);
    } on CborFormatException {
      return null;
    }
    if (decoded is! CborMap) return null;
    final root = decoded;
    String? text0(String k) {
      final v = root[k];
      return v is CborText ? v.text : null;
    }

    final a = root['a'];
    final sFlag = root['s'];
    final m = root['m'];
    final t = root['t'];
    final nut10 = root['nut10'];
    final transports = <PaymentTransport>[];
    if (t is CborArray) {
      for (final item in t.items) {
        if (item is! CborMap) return null;
        final tt = item['t'];
        final ta = item['a'];
        if (tt is! CborText || ta is! CborText) return null;
        transports.add(PaymentTransport(type: tt.text, target: ta.text));
      }
    }
    String? kind;
    String? data;
    if (nut10 is CborMap) {
      final k = nut10['k'];
      final d = nut10['d'];
      if (k is CborText) kind = k.text;
      if (d is CborText) data = d.text;
    }
    return SakoPaymentRequest(
      id: text0('i'),
      amount: a is CborUint ? a.value.toInt() : null,
      unit: text0('u'),
      singleUse:
          sFlag is CborSimple && sFlag.value == 21
              ? true
              : sFlag is CborSimple && sFlag.value == 20
              ? false
              : null,
      mints: [
        if (m is CborArray)
          for (final x in m.items)
            if (x is CborText) x.text,
      ],
      description: text0('d'),
      transports: transports,
      lockKind: kind,
      lockData: data,
    );
  }

  /// Builds a `creqA...` string (used for tests and examples). Fields that
  /// are null are left out.
  String encode() {
    final entries = <MapEntry<Cbor, Cbor>>[];
    void put(String k, Cbor v) => entries.add(MapEntry(CborText(k), v));
    if (id != null) put('i', CborText(id!));
    if (amount != null) put('a', CborUint.int(amount!));
    if (unit != null) put('u', CborText(unit!));
    if (singleUse != null) {
      put('s', CborSimple(singleUse! ? 21 : 20));
    }
    if (mints.isNotEmpty)
      put('m', CborArray([for (final x in mints) CborText(x)]));
    if (description != null) put('d', CborText(description!));
    if (transports.isNotEmpty) {
      put(
        't',
        CborArray([
          for (final x in transports)
            CborMap([
              MapEntry(CborText('t'), CborText(x.type)),
              MapEntry(CborText('a'), CborText(x.target)),
            ]),
        ]),
      );
    }
    if (lockKind != null && lockData != null) {
      put(
        'nut10',
        CborMap([
          MapEntry(CborText('k'), CborText(lockKind!)),
          MapEntry(CborText('d'), CborText(lockData!)),
        ]),
      );
    }
    final Uint8List out = encodeCbor(CborMap(entries));
    return 'creqA${encodeBase64Url(out)}';
  }

  @override
  String toString() =>
      'SakoPaymentRequest(id: $id, amount: $amount, unit: $unit, '
      'transports: ${transports.map((t) => t.type).toList()}, '
      'locked: ${p2pkPubkey != null})';
}
