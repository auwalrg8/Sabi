import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sabi_wallet/core/services/logger_service.dart';
import 'package:sabi_wallet/features/trade/presentation/providers/marketplace_providers.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens [uri] in another app; returns false when nothing handled it.
typedef ExternalLauncher = Future<bool> Function(Uri uri);

/// Default [ExternalLauncher] using `url_launcher`.
Future<bool> launchExternal(Uri uri) async {
  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (e) {
    // Scheme only: the URI may contain a phone number or message text.
    LoggerService.warn('Could not open ${uri.scheme} link: ${e.runtimeType}');
    return false;
  }
}

/// External link launcher (wa.me, tel:, nostr:). Overridden in tests.
final externalLauncherProvider = Provider<ExternalLauncher>(
  (ref) => launchExternal,
);

/// The user's saved default phone / WhatsApp number (E.164), or null.
final savedPhoneNumberProvider = FutureProvider<String?>(
  (ref) => ref.watch(marketplacePrefsProvider).phoneNumber(),
);

/// Opens [uri] with the [externalLauncherProvider]; shows [failure] in a
/// snackbar when no app could open it.
Future<void> openExternal(
  BuildContext context,
  WidgetRef ref,
  Uri? uri, {
  required String failure,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final ok = uri != null && await ref.read(externalLauncherProvider)(uri);
  if (!ok) {
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(failure)));
  }
}
