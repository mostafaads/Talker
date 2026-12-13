import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:talker/ledger.dart';
import 'package:talker/receipt_split_api.dart';

const transaction = '3def8d24-ecd9-44e9-a09d-3fce4ad94b9c';
const evidence = '2ed6d5eb-4e40-4959-9f0e-959a6b7596ba';
const decision = '725e4298-ff85-4f78-9212-146afa014e22';
const token = 'synthetic-fixture-token-aaaaaaaaaaaaaaaa';

final expense = LedgerEntry(
  eventId: '81e5ad99-26f7-45f6-9749-51286723e914',
  transactionId: transaction,
  occurredAt: DateTime.utc(2026, 12, 13),
  timeZone: ledgerTimeZone,
  merchant: 'Synthetic split expense',
  amountMinor: 4246,
  currency: 'EGP',
  categoryId: uncategorized,
  source: 'manual_cash',
  status: 'confirmed',
);

const allocations = [
  {'category_id': 'shopping', 'subcategory_id': null, 'amount_minor': 2600},
  {'category_id': 'groceries', 'subcategory_id': null, 'amount_minor': 1646},
];

const approval = {
  'approved': true,
  'transaction_id': transaction,
  'evidence_id': evidence,
  'currency': 'EGP',
  'allocations': allocations,
};

final saved = {
  'decision_id': decision,
  'transaction_id': transaction,
  'evidence_id': evidence,
  'currency': 'EGP',
  'expense_total_minor': 4246,
  'allocations': allocations,
};

void main() {
  test(
    'approves only the explicit allocation and can reopen or replay it',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final requests = <String>[];
      var unsupported = true;
      server.listen((request) async {
        expect(request.headers.value('authorization'), 'Bearer $token');
        final response = request.response;
        if (request.method == 'GET') {
          expect(request.uri.path, '/v1/receipt-spending-splits/$transaction');
          if (unsupported) {
            response.statusCode = 404;
            response.write('Route unavailable');
          } else if (requests.isEmpty) {
            response.statusCode = 404;
            response.write('{"error":"receipt_split_not_found"}');
          } else {
            response.write(jsonEncode(saved));
          }
        } else {
          expect(request.method, 'PUT');
          expect(request.uri.path, '/v1/receipt-split-decisions/$decision');
          requests.add(await utf8.decoder.bind(request).join());
          response.statusCode = requests.length == 1 ? 201 : 200;
          response.write(jsonEncode(saved));
        }
        await response.close();
      });
      final endpoint = Uri.parse('http://127.0.0.1:${server.port}');
      final api = ReceiptSplitApi(endpoint, token, debug: true);
      await expectLater(
        api.read(expense),
        throwsA(
          isA<ReceiptSplitError>().having(
            (error) => error.message,
            'message',
            contains('does not support'),
          ),
        ),
      );
      expect(requests, isEmpty);
      unsupported = false;
      expect(await api.read(expense), isNull);
      expect(requests, isEmpty);
      final payload = jsonEncode(approval);
      await api.approve(expense, decision, payload);
      final reopened = await ReceiptSplitApi(
        endpoint,
        token,
        debug: true,
      ).read(expense);
      expect(reopened?.allocations.map(receiptAllocationJson), allocations);
      await api.approve(expense, decision, payload);
      expect(requests, [payload, payload]);
      expect(jsonDecode(requests.first), approval);
    },
  );

  test(
    'rejects an acknowledgement for a mismatched total or invalid allocation',
    () {
      expect(
        () => ReceiptSplit.fromResponse({
          ...saved,
          'expense_total_minor': 4247,
        }, expense),
        throwsFormatException,
      );
      expect(
        () => ReceiptSplit.fromResponse({
          ...saved,
          'allocations': [null, null],
        }, expense),
        throwsFormatException,
      );
    },
  );
}
