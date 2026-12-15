import 'package:flutter_test/flutter_test.dart';
import 'package:sabi_wallet/features/trade/presentation/listing_report.dart';

import 'marketplace_listing_test.dart' show sampleListing;
import 'marketplace_test_helpers.dart';

void main() {
  test(
    'report email goes to support with the listing ids and no private data',
    () {
      final uri = listingReportUri(sampleListing());
      expect(uri.scheme, 'mailto');
      expect(uri.path, reportEmail);
      expect(uri.toString().contains('+'), isFalse);
      final body = Uri.decodeComponent(uri.toString().split('body=').last);
      expect(body, contains('Listing id: abc123'));
      expect(body, contains('Seller pubkey: ${pubOf(sellerKey)}'));
      expect(
        Uri.decodeComponent(uri.queryParameters['subject']!),
        contains('report'),
      );
    },
  );
}
