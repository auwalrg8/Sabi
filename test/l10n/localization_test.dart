import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/core/services/secure_storage_service.dart';
import 'package:sabi_wallet/l10n/app_localizations.dart';
import 'package:sabi_wallet/l10n/language_provider.dart';
import 'package:sabi_wallet/l10n/localization.dart';

const _locales = ['en', 'ha', 'yo'];

/// Skeleton packs added in l10n phase 1. They hold the English source text
/// until native speakers translate them, and are not offered in the app yet.
const _skeletonLocales = ['ig', 'pcm'];

/// Message keys (no `@` metadata) and values of lib/l10n/app_<code>.arb.
Map<String, String> _arb(String code) {
  final raw =
      jsonDecode(File('lib/l10n/app_$code.arb').readAsStringSync())
          as Map<String, dynamic>;
  return {
    for (final e in raw.entries)
      if (!e.key.startsWith('@')) e.key: e.value as String,
  };
}

/// `{name}` placeholders used in an ARB message.
Set<String> _placeholders(String message) =>
    RegExp(r'\{(\w+)').allMatches(message).map((m) => m.group(1)!).toSet();

void main() {
  group('ARB files', () {
    final en = _arb('en');

    test('English template is not empty', () {
      expect(en.length, greaterThan(100));
    });

    for (final code in _locales.where((c) => c != 'en')) {
      group(code, () {
        final other = _arb(code);

        test('defines every English key', () {
          final missing = en.keys.where((k) => !other.containsKey(k)).toList();
          expect(missing, isEmpty, reason: 'missing in app_$code.arb');
        });

        test('has no keys English lacks', () {
          final extra = other.keys.where((k) => !en.containsKey(k)).toList();
          expect(extra, isEmpty, reason: 'unknown keys in app_$code.arb');
        });

        test('has no empty messages', () {
          final empty =
              other.entries
                  .where((e) => e.value.trim().isEmpty)
                  .map((e) => e.key)
                  .toList();
          expect(empty, isEmpty);
        });

        test('keeps the same placeholders as English', () {
          final mismatched = <String>[];
          for (final key in en.keys.where(other.containsKey)) {
            if (!setEquals(
              _placeholders(en[key]!),
              _placeholders(other[key]!),
            )) {
              mismatched.add(key);
            }
          }
          expect(mismatched, isEmpty);
        });
      });
    }
  });

  group('skeleton ARB files (ig, pcm)', () {
    final en = _arb('en');

    for (final code in _skeletonLocales) {
      test('$code has every English key with the English source text', () {
        final skel = _arb(code);
        expect(skel.keys.toSet(), en.keys.toSet());
        final changed = en.keys
            .where((k) => skel[k] != en[k])
            .toList(growable: false);
        expect(
          changed,
          isEmpty,
          reason:
              'app_$code.arb is a skeleton: values must stay English until a '
              'native speaker translates them. Update this test when real '
              'translations land.',
        );
      });

      test('$code is marked as a skeleton', () {
        final raw =
            jsonDecode(File('lib/l10n/app_$code.arb').readAsStringSync())
                as Map<String, dynamic>;
        expect(raw['@@locale'], code);
        expect(raw['@@x-status'], contains('SKELETON'));
      });
    }
  });

  group('generated AppLocalizations', () {
    test(
      'generated classes cover English, Hausa, Yoruba and the skeletons',
      () {
        expect(
          AppLocalizations.supportedLocales.map((l) => l.languageCode).toSet(),
          {..._locales, ..._skeletonLocales},
        );
      },
    );

    test('the app still offers only English, Hausa and Yoruba', () {
      expect(
        Localization.supportedLocales.map((l) => l.languageCode).toSet(),
        _locales.toSet(),
      );
    });

    test('skeleton ig and pcm are not wired into the language picker', () {
      for (final code in _skeletonLocales) {
        expect(Localization.getLocale(code), const Locale('en'), reason: code);
      }
      expect(Localization.getLocaleCode('Igbo'), 'en');
      expect(Localization.getLocaleCode('Pidgin'), 'en');
    });

    test('matches the ARB files (regenerate with flutter gen-l10n)', () {
      for (final code in _locales) {
        final arb = _arb(code);
        final l10n = lookupAppLocalizations(Locale(code));
        expect(l10n.send, arb['send'], reason: code);
        expect(l10n.receive, arb['receive'], reason: code);
        expect(l10n.settings, arb['settings'], reason: code);
        expect(l10n.totalBalance, arb['totalBalance'], reason: code);
      }
    });
  });

  group('Localization helpers', () {
    test('display name <-> code round-trips', () {
      for (final code in _locales) {
        expect(
          Localization.getLocaleCode(Localization.getDisplayName(code)),
          code,
        );
      }
    });

    test('unknown values fall back to English', () {
      expect(Localization.getLocaleCode('Klingon'), 'en');
      expect(Localization.getDisplayName('xx'), 'English');
      expect(Localization.getLocale('xx'), const Locale('en'));
    });
  });

  group('language switch', () {
    Widget app() => ProviderScope(
      child: Consumer(
        builder:
            (context, ref, _) => MaterialApp(
              locale: ref.watch(languageProvider),
              localizationsDelegates: Localization.delegates,
              supportedLocales: Localization.supportedLocales,
              home: Builder(
                builder: (context) => Text(AppLocalizations.of(context)!.send),
              ),
            ),
      ),
    );

    testWidgets('switching language changes visible text and is saved', (
      tester,
    ) async {
      FlutterSecureStorage.setMockInitialValues({});
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(find.text(_arb('en')['send']!), findsOneWidget);

      final container = ProviderScope.containerOf(
        tester.element(find.byType(MaterialApp)),
      );
      final storage = SecureStorageService();

      for (final (name, code) in [
        ('Hausa', 'ha'),
        ('Yoruba', 'yo'),
        ('English', 'en'),
      ]) {
        await tester.runAsync(
          () => container.read(languageProvider.notifier).setLanguage(name),
        );
        await tester.pumpAndSettle();
        expect(find.text(_arb(code)['send']!), findsOneWidget, reason: name);
        expect(
          await tester.runAsync(() => storage.read(key: 'language')),
          name,
        );
      }
    });

    testWidgets('restores the saved language on start', (tester) async {
      FlutterSecureStorage.setMockInitialValues({'language': 'Yoruba'});
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(find.text(_arb('yo')['send']!), findsOneWidget);
    });
  });
}
