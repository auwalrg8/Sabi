import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/sako/domain/sako_links.dart';

/// Every `<tag ...>...</tag>` or `<tag .../>` block named [tag].
List<String> blocks(String xml, String tag) => [
  for (final m in RegExp(
    '<$tag\\b[^>]*?(/>|>.*?</$tag>)',
    dotAll: true,
  ).allMatches(xml))
    m.group(0)!,
];

String attr(String block, String name) =>
    RegExp('$name="([^"]*)"').firstMatch(block)?.group(1) ?? '';

void main() {
  final manifests =
      [
        for (final v in ['main', 'debug', 'profile'])
          File('android/app/src/$v/AndroidManifest.xml'),
      ].where((f) => f.existsSync()).toList();
  final main =
      File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
  final mainNoComments = main.replaceAll(
    RegExp('<!--.*?-->', dotAll: true),
    '',
  );

  test('no SMS or MMS permission in any manifest', () {
    expect(manifests, isNotEmpty);
    const banned = [
      'READ_SMS',
      'RECEIVE_SMS',
      'SEND_SMS',
      'WRITE_SMS',
      'RECEIVE_MMS',
      'RECEIVE_WAP_PUSH',
      'READ_CELL_BROADCASTS',
      'BROADCAST_SMS',
    ];
    for (final f in manifests) {
      final xml = f.readAsStringSync();
      final perms = [
        for (final b in [
          ...blocks(xml, 'uses-permission'),
          ...blocks(xml, 'uses-permission-sdk-23'),
        ])
          attr(b, 'android:name'),
      ];
      for (final p in perms) {
        for (final bad in banned) {
          expect(p, isNot(endsWith('.$bad')), reason: '${f.path}: $p');
        }
      }
      expect(xml, isNot(contains('SMS_RECEIVED')), reason: f.path);
    }
  });

  test('no SMS reading or sending code in the app', () {
    final sources = [
      ...Directory('android/app/src').listSync(recursive: true),
      ...Directory('lib').listSync(recursive: true),
      ...Directory('ios/Runner').listSync(recursive: true),
    ].whereType<File>().where(
      (f) => RegExp(r'\.(kt|java|dart|swift|m|xml)$').hasMatch(f.path),
    );
    final banned = RegExp(
      r'SmsManager|SmsRetriever|SmsMessage|Telephony\.Sms|'
      r'content://sms|SMS_RECEIVED|MFMessageComposeViewController|'
      r'android\.permission\.(READ|RECEIVE|SEND|WRITE)_SMS',
    );
    for (final f in sources) {
      if (f.path.endsWith('_test.dart')) continue;
      expect(banned.hasMatch(f.readAsStringSync()), isFalse, reason: f.path);
    }
  });

  test('MainActivity keeps only its launcher filter', () {
    final activities = blocks(mainNoComments, 'activity');
    final mainActivity = activities.singleWhere(
      (a) => attr(a, 'android:name') == '.MainActivity',
    );
    final filters = blocks(mainActivity, 'intent-filter');
    expect(filters, hasLength(1));
    expect(filters.single, contains('android.intent.action.MAIN'));
    expect(filters.single, contains('android.intent.category.LAUNCHER'));
    expect(attr(mainActivity, 'android:launchMode'), 'singleTop');
  });

  test('SakoInboundActivity: disabled by default, share and link filters', () {
    final sako = blocks(
      mainNoComments,
      'activity',
    ).singleWhere((a) => attr(a, 'android:name') == '.SakoInboundActivity');
    expect(attr(sako, 'android:enabled'), 'false');
    expect(attr(sako, 'android:exported'), 'true');
    final filters = blocks(sako, 'intent-filter');
    expect(filters, hasLength(3));

    final share = filters.singleWhere((f) => f.contains('action.SEND"'));
    expect(share, contains('android.intent.category.DEFAULT'));
    expect(
      attr(blocks(share, 'data').single, 'android:mimeType'),
      'text/plain',
    );

    final custom = filters.singleWhere(
      (f) =>
          attr(blocks(f, 'data').first, 'android:scheme') == SakoLinks.scheme,
    );
    expect(custom, contains('android.intent.action.VIEW'));
    expect(custom, contains('android.intent.category.BROWSABLE'));

    final appLink = filters.singleWhere((f) => f.contains('autoVerify'));
    expect(attr(appLink, 'android:autoVerify'), 'true');
    final data = blocks(appLink, 'data').single;
    expect(attr(data, 'android:scheme'), 'https');
    expect(attr(data, 'android:host'), r'${sakoAppLinkHost}');
    expect(attr(data, 'android:path'), SakoLinks.appLinkPath);
  });

  test('App Link host is one placeholder, not a real domain', () {
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    final m =
        RegExp(
          r'manifestPlaceholders\["sakoAppLinkHost"\]\s*=\s*"([^"]+)"',
        ).allMatches(gradle).toList();
    expect(m, hasLength(1));
    expect(m.single.group(1), endsWith('.invalid'));
    expect(SakoLinks.appLinkHost, isNull);
    expect(SakoLinks.appLinkBase, isNull);
    for (final text in [
      main,
      gradle,
      File('ios/Runner/Info.plist').readAsStringSync(),
    ]) {
      expect(text, isNot(contains('sabiwallet.online')));
      expect(text, isNot(contains('sabiwallet.xyz')));
    }
  });

  test('sms: is queryable for url_launcher', () {
    final queries = blocks(mainNoComments, 'queries').single;
    expect(
      blocks(queries, 'intent').any(
        (i) =>
            i.contains('android.intent.action.VIEW') &&
            attr(blocks(i, 'data').single, 'android:scheme') == 'sms',
      ),
      isTrue,
    );
  });

  test('iOS: sako URL scheme, deep-link routing off, no fake domain', () {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    expect(plist, contains('<string>sako</string>'));
    expect(
      RegExp(
        r'<key>FlutterDeepLinkingEnabled</key>\s*<false/>',
      ).hasMatch(plist),
      isTrue,
    );
    expect(plist, isNot(contains('associated-domains')));
    final entitlements = Directory('ios/Runner')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.entitlements'));
    for (final f in entitlements) {
      expect(f.readAsStringSync(), isNot(contains('applinks:')));
    }
  });
}
