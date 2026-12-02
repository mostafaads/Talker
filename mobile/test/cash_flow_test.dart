import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:talker/cash_flow.dart';
import 'package:talker/ledger.dart';
import 'package:talker/sync.dart';

import 'desktop_sync_test.dart' show TestOutbox, token;

class _CashFlowCache implements CashFlowStore {
  CashFlowCheckpoint saved = (cursor: 'obsolete-v2', complete: true);
  final records = <String, CashFlowRecord>{};
  final replaces = <bool>[];

  @override
  Future<CashFlowCheckpoint> checkpoint(String endpoint) async => saved;

  @override
  Future<void> applyPage(
    String endpoint,
    String? cursor,
    List<CashFlowRecord> entries, {
    required bool replace,
    required bool complete,
  }) async {
    replaces.add(replace);
    if (replace) records.clear();
    for (final entry in entries) {
      records[entry.transactionId] = entry;
    }
    saved = (cursor: cursor, complete: complete);
  }
}

void main() {
  final contract =
      jsonDecode(
            File('../tests/fixtures/cashflow_contract.json').readAsStringSync(),
          )
          as Map;
  final exchanges = contract['http_exchanges'] as Map;
  final first = exchanges['v2_first_page']['response']['body'] as Map;
  final reset = exchanges['v2_cross_scope_cursor']['response'] as Map;
  final more = first['next_cursor'] as String;
  final later = <Map<String, Object?>>[];
  for (final item in (contract['event_cases'] as List).skip(2)) {
    final request = Map<String, Object?>.from(item['request'] as Map);
    final expected = item['expected'] as Map;
    later.add({
      ...request,
      'source': request['type'],
      'transaction_id': expected['transaction_id'],
      'kind': expected['kind'],
      'status': 'confirmed',
    });
  }

  test(
    'v2 reopens a scoped cursor after an interruption without touching v1',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final endpoint = Uri.parse('http://127.0.0.1:${server.port}');
      final v1 = <String?>[];
      final v2 = <String?>[];
      final outbox = TestOutbox()..dueIds = [];
      outbox.checkpoints[endpoint.origin] = 'existing-v1';
      final store = _CashFlowCache();
      var interrupted = true;
      server.listen((request) async {
        final after = request.uri.queryParameters['after'];
        switch (request.uri.path) {
          case '/health':
            request.response.write('{"status":"ok"}');
          case '/v1/transactions':
            v1.add(after);
            request.response.write(
              '{"records":[],"has_more":false,"next_cursor":"existing-v1"}',
            );
          case '/v2/transactions':
            expect(
              request.headers.value(HttpHeaders.authorizationHeader),
              'Bearer $token',
            );
            v2.add(after);
            if (after == 'obsolete-v2') {
              request.response.statusCode = reset['status'] as int;
              request.response.write(jsonEncode(reset['body']));
            } else if (after == null) {
              request.response.write(jsonEncode(first));
            } else if (interrupted) {
              interrupted = false;
              request.response.statusCode = 503;
            } else {
              request.response.write(
                jsonEncode({
                  'records': after == more ? later : [],
                  'has_more': false,
                  'next_cursor': 'final-v2',
                }),
              );
            }
          default:
            request.response.statusCode = 404;
        }
        await request.response.close();
      });

      final worker = DesktopSync(outbox, cashFlow: store);
      await worker.run(endpoint, token);
      expect(store.saved, (cursor: more, complete: false));
      expect(store.records, hasLength(2));
      expect(outbox.checkpoints[endpoint.origin], 'existing-v1');

      await worker.run(endpoint, token);
      expect(v1, ['existing-v1', 'existing-v1']);
      expect(v2, ['obsolete-v2', null, more, more]);
      expect(store.replaces, [true, false]);
      expect(store.saved, (cursor: 'final-v2', complete: true));
      final summary = CashFlowSummary(
        store.records.values,
        const [],
        SpendingRange(DateTime.utc(2026, 11, 30), DateTime.utc(2026, 11, 30)),
      );
      expect(summary.totals['EGP'], (
        moneyIn: 100000,
        moneyOut: 15000,
        queued: 0,
        blocked: 0,
      ));
      expect(summary.totals['USD']?.moneyIn, 12500);
      final sources = contract['income_sources'] as List;
      expect(summary.incomeBySource, {
        'EGP': {sources[0]['source_id']: 100000},
        'USD': {sources[1]['source_id']: 12500},
      });
      final salary = store.records.values.firstWhere(
        (entry) => entry.incomeSourceId == sources[0]['source_id'],
      );
      final samePeriod = CashFlowRecord.fromMap({
        ...salary.data,
        'event_id': 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
        'transaction_id': 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
        'amount_minor': 5000,
      });
      final outOfPeriod = CashFlowRecord.fromMap({
        ...salary.data,
        'event_id': 'cccccccc-cccc-4ccc-8ccc-cccccccccccc',
        'transaction_id': 'dddddddd-dddd-4ddd-8ddd-dddddddddddd',
        'occurred_at': '2026-11-30T22:00:00Z',
      });
      final grouped = CashFlowSummary(
        [salary, samePeriod, outOfPeriod],
        const [],
        SpendingRange(DateTime.utc(2026, 11, 30), DateTime.utc(2026, 11, 30)),
      );
      expect(grouped.incomeBySource['EGP'], {sources[0]['source_id']: 105000});

      expect(
        summary.entries.where((row) => row.kind == CashFlowKind.transfer),
        hasLength(1),
      );
      expect(outbox.replacements, isEmpty);
    },
  );
}
