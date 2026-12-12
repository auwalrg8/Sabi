import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sabi_wallet/features/shorguard/data/shorguard_service.dart';
import 'package:sabi_wallet/features/shorguard/domain/exposure_report.dart';
import 'package:sabi_wallet/features/shorguard/domain/exposure_request.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';

/// Turns user input into a Shorguard report.
class ExposureChecker {
  const ExposureChecker(this._service);

  final ShorguardService _service;

  /// Checks free text (addresses, xpubs, descriptors, raw transactions).
  ///
  /// Throws [ExposureInputException] for input refused before it reaches
  /// Shorguard (including anything that looks like a secret),
  /// [ShorguardException] when Shorguard rejects it, and [FormatException]
  /// if the report can't be read.
  Future<ExposureReport> check(String input) async =>
      checkRequest(ExposureRequest.parse(input));

  Future<ExposureReport> checkRequest(ExposureRequest request) async {
    final json = await _service.classifyJson(request.toJson());
    return ExposureReport.parse(json);
  }
}

final exposureCheckerProvider = Provider<ExposureChecker>(
  (ref) => ExposureChecker(ref.watch(shorguardServiceProvider)),
);

/// Loads the wallet's public on-chain receive address, or null when the
/// wallet can't give one. Only the address is used: never keys or seeds.
typedef ReceiveAddressLoader = Future<String?> Function();

final receiveAddressLoaderProvider = Provider<ReceiveAddressLoader>(
  (ref) => () async {
    try {
      // The same static deposit address the Receive screen shows (cached by
      // the wallet after the first request).
      return await BreezSparkService.getBitcoinAddress();
    } catch (_) {
      return null;
    }
  },
);
