import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:talker/bank_alert_api.dart';

void main() {
  test(
    'submits the desktop wire fixture and explicitly links the suggested expense',
    () async {
      final fixture =
          jsonDecode(
                File(
                  '../tests/fixtures/bank_alert_review.json',
                ).readAsStringSync(),
              )
              as Map;
      final exchanges = fixture['exchanges'] as Map;
      final order = [
        'submit',
        'replay',
        'wrong_account',
        'pending',
        'link',
      ].iterator;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      const token = 'synthetic-alert-token-aaaaaaaaaaaaaaaaa';
      server.listen((request) async {
        expect(order.moveNext(), isTrue);
        final step = exchanges[order.current] as Map;
        expect(request.method, step['method']);
        expect(request.uri.path, step['path']);
        expect(
          request.headers.value(HttpHeaders.authorizationHeader),
          'Bearer $token',
        );
        if (request.method == 'PUT') {
          expect(
            jsonDecode(await utf8.decoder.bind(request).join()),
            step['request'],
          );
        }
        request.response.statusCode = step['response']['status'] as int;
        request.response.write(jsonEncode(step['response']['body']));
        await request.response.close();
      });
      final api = BankAlertApi(
        Uri.parse('http://127.0.0.1:${server.port}'),
        token,
        debug: true,
      );
      final id = (exchanges['submit']['path'] as String).split('/').last;
      final candidate = exchanges['submit']['request'] as Map;
      await api.submit(id, candidate);
      await api.submit(id, candidate);
      await expectLater(
        api.submit(id, exchanges['wrong_account']['request'] as Map),
        throwsA(isA<BankAlertError>()),
      );
      final alert = await api.load(id);
      expect(alert.status, 'pending');
      expect(alert.matches, [fixture['transaction_id']]);
      final decisionId = (exchanges['link']['path'] as String).split('/').last;
      expect(
        await api.decide(decisionId, exchanges['link']['request'] as Map),
        'linked',
      );
      expect(order.moveNext(), isFalse);
    },
  );
}
