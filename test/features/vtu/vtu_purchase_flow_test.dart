import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sabi_wallet/config/vtu_config.dart';
import 'package:sabi_wallet/features/vtu/data/models/models.dart';
import 'package:sabi_wallet/features/vtu/services/vtu_api_service.dart';
import 'package:sabi_wallet/features/vtu/services/vtu_service.dart';
import 'package:sabi_wallet/services/breez_spark_service.dart';
import 'package:sabi_wallet/services/payment_retry_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/fake_breez_sdk.dart';

/// Fixed BTC/NGN rate seeded into the rate cache so no rate API is called.
const _btcNgnRate = 100000000.0;

/// Every HTTP request in this file goes through [_FakeVtuBackend]; nothing
/// reaches the network. VtuApiService gets it through its test seam, and
/// [http.runWithClient] covers code that builds its own client (the LN
/// address resolver and the push-notification webhook).
class _FakeVtuBackend {
  final List<http.Request> requests = [];

  /// Body VTU.ng returns for POST /airtime.
  Map<String, dynamic> airtimeResponse = _order('completed-api');
  int airtimeStatus = 200;

  /// Naira balance VTU.ng reports for the agent wallet.
  double agentBalance = 100000;

  late final MockClient client = MockClient((request) async {
    requests.add(request);
    final url = request.url.toString();
    if (url == VtuConfig.authUrl) {
      return _json({'token': 'test-jwt', 'user_email': 'test@example.com'});
    }
    if (url == '${VtuConfig.apiV2Url}/balance') {
      return _json({
        'code': 'success',
        'data': {'balance': agentBalance, 'currency': 'NGN'},
      });
    }
    if (url == '${VtuConfig.apiV2Url}/airtime') {
      return _json(airtimeResponse, airtimeStatus);
    }
    // LNURL-pay for the agent's lightning address (any host).
    if (request.url.path.startsWith('/.well-known/lnurlp/')) {
      return _json({
        'callback': 'https://${request.url.host}/lnurl/callback',
        'minSendable': 1000,
        'maxSendable': 100000000000,
        'commentAllowed': 0,
      });
    }
    if (request.url.path == '/lnurl/callback') {
      return _json({'pr': 'lnbc1fakeagentinvoice'});
    }
    return http.Response('not found', 404);
  });

  Iterable<http.Request> to(String path) =>
      requests.where((r) => r.url.toString() == '${VtuConfig.apiV2Url}$path');

  static http.Response _json(Object body, [int status = 200]) =>
      http.Response(jsonEncode(body), status);

  static Map<String, dynamic> _order(String status, {String message = ''}) => {
    'code': 'success',
    'message': message.isEmpty ? 'ORDER ${status.toUpperCase()}' : message,
    'data': {
      'order_id': 'vtu-order-1',
      'request_id': 'airtime_1',
      'status': status,
      'phone': '08031234567',
      'amount': 1000,
      'amount_charged': 980,
    },
  };
}

void main() {
  late _FakeVtuBackend backend;
  late FakeBreezSdk sdk;

  Future<T> withHttp<T>(Future<T> Function() body) =>
      http.runWithClient(body, () => backend.client);

  Future<VtuOrder> buyAirtime() => withHttp(
    () => VtuService.processAirtimePurchase(
      phone: '0803 123 4567',
      networkCode: 'MTN',
      amountNaira: 1000,
    ),
  );

  setUpAll(() async {
    Hive.init(Directory.systemTemp.createTempSync('vtu_flow_test').path);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    backend = _FakeVtuBackend();
    VtuApiService.debugSetHttpClient(backend.client);

    sdk = FakeBreezSdk(balanceSats: 50000);
    BreezSparkService.debugSetSdk(sdk);

    final appBox = await Hive.openBox('app_box');
    await appBox.put('btc_ngn_rate', _btcNgnRate);
    await appBox.put('rate_timestamp', DateTime.now().millisecondsSinceEpoch);
    await (await Hive.openBox('vtu_orders')).clear();
  });

  tearDown(() {
    VtuApiService.debugSetHttpClient(null);
    BreezSparkService.debugSetSdk(null);
  });

  tearDownAll(() async {
    await PaymentRetryService.stop();
    await Hive.close();
  });

  // ₦1000 + 2% markup at ₦100m/BTC.
  const expectedSats = 1020;

  group('VtuApiService', () {
    test(
      'authenticates once, then sends the order with a bearer token',
      () async {
        final res = await VtuApiService.buyAirtime(
          phone: '08031234567',
          networkCode: 'MTN',
          amount: 1000,
        );

        expect(res.success, isTrue);
        expect(res.transactionId, 'vtu-order-1');
        final order = backend.to('/airtime').single;
        expect(order.headers['Authorization'], 'Bearer test-jwt');
        final body = jsonDecode(order.body) as Map<String, dynamic>;
        expect(body['service_id'], 'mtn');
        expect(body['amount'], 1000);
        expect(body['request_id'], startsWith('airtime_'));
      },
    );

    test('maps provider error codes to typed errors', () async {
      backend.airtimeResponse = {
        'code': 'insufficient_funds',
        'message': 'Insufficient wallet balance',
      };
      backend.airtimeStatus = 400;
      final res = await VtuApiService.buyAirtime(
        phone: '08031234567',
        networkCode: 'MTN',
        amount: 1000,
      );
      expect(res.success, isFalse);
      expect(res.errorType, VtuErrorType.vtuInsufficientFunds);
      expect(res.isVtuLiquidityIssue, isTrue);
      expect(res.isRecoverable, isFalse);
    });

    test('a 5xx is reported as service unavailable', () async {
      backend.airtimeResponse = {'code': 'error', 'message': 'boom'};
      backend.airtimeStatus = 503;
      final res = await VtuApiService.buyAirtime(
        phone: '08031234567',
        networkCode: 'MTN',
        amount: 1000,
      );
      expect(res.success, isFalse);
      expect(res.errorType, VtuErrorType.serviceUnavailable);
    });

    test('a refunded order is not a success', () async {
      backend.airtimeResponse = _FakeVtuBackend._order('refunded');
      final res = await VtuApiService.buyAirtime(
        phone: '08031234567',
        networkCode: 'MTN',
        amount: 1000,
      );
      expect(res.success, isFalse);
      expect(res.errorCode, 'refunded');
    });

    test('a transport error becomes a network_error response', () async {
      VtuApiService.debugSetHttpClient(
        MockClient((_) async => throw const SocketException('offline')),
      );
      await expectLater(
        VtuApiService.buyAirtime(
          phone: '08031234567',
          networkCode: 'MTN',
          amount: 1000,
        ),
        throwsA(
          isA<VtuApiException>().having((e) => e.code, 'code', 'network_error'),
        ),
      );
    });
  });

  group('VtuService.processAirtimePurchase (deliver first, then charge)', () {
    test(
      'success: delivers, charges the user once, marks the order completed',
      () async {
        final order = await buyAirtime();

        expect(order.status, VtuOrderStatus.completed);
        expect(order.amountSats, expectedSats);
        expect(order.token, 'vtu-order-1');
        expect(order.errorMessage, isNull);
        expect(backend.to('/airtime'), hasLength(1));
        final body =
            jsonDecode(backend.to('/airtime').single.body)
                as Map<String, dynamic>;
        expect(body['phone'], '08031234567', reason: 'phone is normalised');

        // Charged exactly once, for the quoted amount, after delivery.
        expect(sdk.sendRequests, hasLength(1));
        expect(sdk.prepareRequests.single.amount, BigInt.from(expectedSats));

        final stored = await VtuService.getOrder(order.id);
        expect(stored!.status, VtuOrderStatus.completed);
      },
      skip:
          VtuConfig.lightningAddress.contains('@')
              ? false
              : 'needs agentLightningAddress (CI uses the .example template)',
    );

    test('provider failure: order fails and the user is NOT charged', () async {
      backend.airtimeResponse = {
        'code': 'product_unavailable',
        'message': 'MTN airtime unavailable',
      };
      backend.airtimeStatus = 400;

      Object? error;
      try {
        await buyAirtime();
      } catch (e) {
        error = e;
      }

      expect(
        error,
        isA<VtuDeliveryException>().having(
          (e) => e.isServiceUnavailable,
          'isServiceUnavailable',
          isTrue,
        ),
      );
      expect(sdk.prepareRequests, isEmpty);
      expect(sdk.sendRequests, isEmpty);

      final orders = await VtuService.getAllOrders();
      expect(orders.single.status, VtuOrderStatus.failed);
      expect(orders.single.errorMessage, contains('temporarily unavailable'));
    });

    test(
      'refunded by provider: order fails and the user is NOT charged',
      () async {
        backend.airtimeResponse = _FakeVtuBackend._order('refunded');

        await expectLater(buyAirtime(), throwsA(isA<VtuDeliveryException>()));
        expect(sdk.sendRequests, isEmpty);
        final orders = await VtuService.getAllOrders();
        expect(orders.single.status, VtuOrderStatus.failed);
      },
    );

    test(
      'insufficient user balance: rejected before calling the provider',
      () async {
        sdk.balanceSats = expectedSats - 1;

        await expectLater(
          buyAirtime(),
          throwsA(isA<InsufficientBalanceException>()),
        );
        expect(backend.to('/airtime'), isEmpty);
        expect(sdk.sendRequests, isEmpty);
        expect(await VtuService.getAllOrders(), isEmpty);
      },
    );

    test('low agent liquidity: rejected before calling the provider', () async {
      backend.agentBalance = 500;

      await expectLater(buyAirtime(), throwsA(isA<VtuServiceException>()));
      expect(backend.to('/airtime'), isEmpty);
      expect(sdk.sendRequests, isEmpty);
    });

    test(
      'settlement failure after delivery: order still completes, retry queued',
      () async {
        sdk.prepareError = Exception('route not found');

        final order = await buyAirtime();

        expect(order.status, VtuOrderStatus.completed);
        expect(order.errorMessage, contains('settlement pending'));
        expect(sdk.sendRequests, isEmpty);
        final retries = await Hive.openBox('payment_retries');
        final entries = retries.values
            .map((v) => jsonDecode(v as String) as Map<String, dynamic>)
            .where((e) => e['orderId'] == order.id);
        expect(entries, hasLength(1));
        expect(entries.single['sats'], expectedSats);
        await PaymentRetryService.stop();
      },
    );
  });

  group('legacy refunds', () {
    Future<VtuOrder> seed(RefundStatus refundStatus) async {
      final order = VtuOrder(
        id: 'legacy-${refundStatus.name}',
        serviceType: VtuServiceType.airtime,
        recipient: '08031234567',
        amountNaira: 1000,
        amountSats: expectedSats,
        status: VtuOrderStatus.failed,
        createdAt: DateTime(2025, 1, 1),
        refundStatus: refundStatus,
        refundInvoice: 'lnbc1refund',
        refundRequestedAt: DateTime(2025, 1, 1, 0, 5),
      );
      await Hive.box('vtu_orders').put(order.id, jsonEncode(order.toJson()));
      return order;
    }

    test(
      'a requested refund is listed as pending and can be completed',
      () async {
        final order = await seed(RefundStatus.requested);
        expect(
          (await VtuService.getOrdersWithPendingRefunds()).map((o) => o.id),
          [order.id],
        );

        final done = await VtuService.markRefundCompleted(order.id);

        expect(done!.status, VtuOrderStatus.refunded);
        expect(done.refundStatus, RefundStatus.completed);
        expect(done.refundCompletedAt, isNotNull);
        expect(await VtuService.getOrdersWithPendingRefunds(), isEmpty);
      },
    );

    test('a requested refund can be cancelled', () async {
      final order = await seed(RefundStatus.requested);

      final cancelled = await VtuService.cancelRefundRequest(order.id);

      expect(cancelled!.refundStatus, RefundStatus.none);
      expect(cancelled.refundInvoice, isNull);
      expect(cancelled.status, VtuOrderStatus.failed);
    });

    test('completing or cancelling without a pending refund throws', () async {
      final order = await seed(RefundStatus.none);
      await expectLater(
        VtuService.markRefundCompleted(order.id),
        throwsA(isA<RefundException>()),
      );
      await expectLater(
        VtuService.cancelRefundRequest(order.id),
        throwsA(isA<RefundException>()),
      );
      expect(await VtuService.markRefundCompleted('missing'), isNull);
    });
  });
}
