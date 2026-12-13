import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:talker/bank_alert_api.dart';
import 'package:talker/card_posting_review_page.dart';

const debit = '42000000-0000-4000-8000-000000000002';
const authorized = '42000000-0000-4000-8000-000000000003';
const posted = '42000000-0000-4000-8000-000000000001';
const expense = '45000000-0000-4000-8000-000000000001';
const decision = '44000000-0000-4000-8000-000000000010';
const token = 'synthetic-card-posting-aaaaaaaaaaaaa';

void main() {
  test(
    'authorization and duplicates cannot confirm, and an explicit posting replays unchanged',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var reads = 0;
      final writes = <String>[];
      const approval = {
        'action': 'confirm_existing',
        'approved': true,
        'debit_id': debit,
        'posted_evidence_id': posted,
        'transaction_id': expense,
        'expected_revision': posted,
      };
      server.listen((request) async {
        expect(
          request.headers.value(HttpHeaders.authorizationHeader),
          'Bearer $token',
        );
        final response = request.response;
        if (request.method == 'GET') {
          expect(request.uri.path, '/v2/card-postings/$debit');
          final state = reads++;
          response.write(
            jsonEncode({
              'debit_id': debit,
              'status': switch (state) {
                0 => 'authorized',
                3 => 'confirmed',
                _ => 'ready_for_review',
              },
              'revision': state == 0
                  ? null
                  : state == 3
                  ? decision
                  : posted,
              'authorization_evidence_ids': [authorized],
              'posted_evidence_ids': [if (state != 0) posted],
              'duplicate_debit_ids': [if (state == 1) expense],
              'transaction_id': state == 3 ? expense : null,
            }),
          );
        } else {
          expect(request.method, 'PUT');
          expect(request.uri.path, '/v2/card-posting-decisions/$decision');
          final body = await utf8.decoder.bind(request).join();
          expect(jsonDecode(body), approval);
          writes.add(body);
          response.statusCode = writes.length == 1 ? 201 : 200;
          response.write(
            jsonEncode({
              'decision_id': decision,
              'revision': decision,
              'status': 'confirmed',
              'debit_id': debit,
              'posted_evidence_id': posted,
              'transaction_id': expense,
            }),
          );
        }
        await response.close();
      });
      final api = BankAlertApi(
        Uri.parse('http://127.0.0.1:${server.port}'),
        token,
        debug: true,
      );
      expect(
        canConfirmSyntheticPosting(await api.loadCardPosting(debit)),
        isFalse,
      );
      expect(
        canConfirmSyntheticPosting(await api.loadCardPosting(debit)),
        isFalse,
      );
      expect(
        canConfirmSyntheticPosting(await api.loadCardPosting(debit)),
        isTrue,
      );
      expect(writes, isEmpty);
      await api.confirmCardPosting(decision, approval);
      await api.confirmCardPosting(decision, approval);
      expect(writes.first, writes.last);
      expect(
        canConfirmSyntheticPosting(await api.loadCardPosting(debit)),
        isFalse,
      );
    },
  );
}
