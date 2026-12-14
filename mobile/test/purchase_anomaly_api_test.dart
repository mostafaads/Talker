import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:talker/purchase_anomaly_api.dart';

void main() {
  test(
    'reads paired hints and rejects invalid cohorts without inventing results',
    () async {
      const first = '18000000-0000-4000-8000-000000000001';
      const closing = '18000000-0000-4000-8000-000000000003';
      const token = 'synthetic-purchase-anomaly-fixture-token';
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var status = 200;
      var transaction = closing;
      var hints = <Object>[
        {
          'reason': 'repeated_amount',
          'transaction_ids': [first, closing],
        },
        {
          'reason': 'high_frequency',
          'transaction_ids': [first, closing],
        },
      ];
      server.listen((request) async {
        expect(request.method, 'GET');
        expect(
          request.uri.toString(),
          '/v1/transactions/$closing/purchase-anomaly-review',
        );
        expect(
          request.headers.value(HttpHeaders.authorizationHeader),
          'Bearer $token',
        );
        request.response.statusCode = status;
        request.response.write(
          jsonEncode({'transaction_id': transaction, 'anomalies': hints}),
        );
        await request.response.close();
      });
      final api = PurchaseAnomalyApi(
        Uri.parse('http://127.0.0.1:${server.port}'),
        token,
        debug: true,
      );
      final result = (await api.load(closing))!;
      expect(result.map((hint) => hint.reason), [
        PurchaseAnomalyReason.repeatedAmount,
        PurchaseAnomalyReason.highFrequency,
      ]);
      expect(result.first.purchases, [first, closing]);

      for (final ids in [
        [closing, first],
        [closing, closing],
        ['not-an-id', closing],
      ]) {
        hints = [
          {'reason': 'repeated_amount', 'transaction_ids': ids},
        ];
        expect(await api.load(closing), isNull);
      }
      hints = [];
      transaction = first;
      expect(await api.load(closing), isNull);
      transaction = closing;
      expect(await api.load(closing), isEmpty);
      status = 404;
      expect(await api.load(closing), isNull);
    },
  );
}
