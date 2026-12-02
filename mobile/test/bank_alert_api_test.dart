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

  test(
    'enrolls explicitly and validates reconciliation decisions and replay',
    () async {
      Map load(String name) =>
          jsonDecode(File('../tests/fixtures/$name.json').readAsStringSync())
              as Map;
      final source = load('bank_source_enrollment');
      final id = source['enrollment_id'] as String;
      final path = '/v1/bank-source-enrollments/$id';
      final ids = load('bank_reconciliation')['ids'] as Map;
      final active = {
        ...source['pending'] as Map,
        'status': 'active',
        'binding': {'source_id': ids['refund'], 'account_id': ids['original']},
      };
      final decisions = load('bank_reconciliation')['exchanges'] as Map;
      final exchanges = [
        for (final status in [201, 200])
          {
            'method': 'PUT',
            'path': path,
            'request': source['request'],
            'response': {'status': status, 'body': source['ack']},
          },
        for (final state in [source['pending'], active, source['revoked']])
          {
            'method': 'GET',
            'path': path,
            'response': {'status': 200, 'body': state},
          },
        for (final name in [
          'refund',
          'refund_replay',
          'refund_id_conflict',
          'reversal',
          'transfer',
          'transfer_replay',
        ])
          decisions[name] as Map,
      ].iterator;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      const token = 'synthetic-alert-token-aaaaaaaaaaaaaaaaa';
      server.listen((request) async {
        expect(exchanges.moveNext(), isTrue);
        final step = exchanges.current;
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
      await api.requestEnrollment(id, 'valu');
      await api.requestEnrollment(id, 'valu');
      expect(await api.loadEnrollment(id, 'valu'), (
        status: 'pending',
        sourceId: null,
        accountId: null,
      ));
      expect(await api.loadEnrollment(id, 'valu'), (
        status: 'active',
        sourceId: ids['refund'],
        accountId: ids['original'],
      ));
      expect(await api.loadEnrollment(id, 'valu'), (
        status: 'revoked',
        sourceId: null,
        accountId: null,
      ));

      Future<String> reconcile(String name) {
        final step = decisions[name] as Map;
        return api.reconcile(
          (step['path'] as String).split('/').last,
          step['request'] as Map,
        );
      }

      expect(await reconcile('refund'), ids['refundTransaction']);
      expect(await reconcile('refund_replay'), ids['refundTransaction']);
      await expectLater(
        reconcile('refund_id_conflict'),
        throwsA(
          isA<BankAlertError>().having(
            (error) => error.reviewAgain,
            'reviewAgain',
            isTrue,
          ),
        ),
      );
      expect(await reconcile('reversal'), ids['reversalTransaction']);
      expect(await reconcile('transfer'), ids['transferTransaction']);
      expect(await reconcile('transfer_replay'), ids['transferTransaction']);
      expect(exchanges.moveNext(), isFalse);
    },
  );
}
