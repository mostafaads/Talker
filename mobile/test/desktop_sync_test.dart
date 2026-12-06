import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:talker/income.dart';
import 'package:talker/ledger.dart';
import 'package:talker/sync.dart';

const eventId = '3f2410b1-0a65-47dd-8ccf-e0ed8f0b8790';
const transactionId = '27a0d9b8-01ff-46af-97bc-fa41caced190';
const token = 'synthetic-test-token-aaaaaaaaaaaaaaaa';
const customNode = '0c02f6b2-8cb0-432f-8644-928dd9a27e00';

class TestOutbox implements Outbox {
  List<String> dueIds = [eventId];
  final acknowledged = <(String, String)>[];
  final failed = <({String id, int retryAt, bool blocked})>[];
  final cached = <String, LedgerEntry>{};
  final checkpoints = <String, String?>{};
  final replacements = <bool>[];
  bool? allowedCategorized;

  @override
  Future<List<QueueRow>> due({bool includeCategorized = true}) async {
    allowedCategorized = includeCategorized;
    return dueIds
        .map(
          (id) => (id: id, payload: jsonEncode({'event_id': id}), attempts: 0),
        )
        .toList();
  }

  @override
  Future<void> acknowledge(String id, String transactionId) async =>
      acknowledged.add((id, transactionId));

  @override
  Future<List<LedgerEntry>> ledger() async => cached.values.toList();

  @override
  Future<String?> ledgerCursor(String endpoint) async => checkpoints[endpoint];

  @override
  Future<void> applyLedgerPage(
    String endpoint,
    String? cursor,
    List<LedgerEntry> records, {
    bool replace = false,
  }) async {
    replacements.add(replace);
    if (replace) cached.clear();
    for (final record in records) {
      cached[record.eventId] = record;
    }
    checkpoints[endpoint] = cursor;
  }

  @override
  Future<void> fail(String id, int retryAt, String error, bool blocked) async =>
      failed.add((id: id, retryAt: retryAt, blocked: blocked));

  @override
  Future<void> enqueue(String merchant, int amount, String categoryId) =>
      throw UnsupportedError('Sync tests supply a fixed event');

  @override
  Future<QueueStatus> status() =>
      throw UnsupportedError('The sync worker only reads due events');
}

class TestIncomeStore implements IncomeStore {
  TestIncomeStore(this.payload);

  final String payload;
  String status = 'queued';
  final sources = <String, IncomeSource>{};

  @override
  Future<List<PendingIncome>> pendingIncome(String origin) async => [
    PendingIncome.fromMap({
      'payload': payload,
      'status': status,
      'source_label': 'Synthetic salary',
    }),
  ];

  @override
  Future<void> applyIncomeSources(
    String origin,
    List<IncomeSource> records,
  ) async {
    for (final source in records) {
      sources[source.id] = source;
    }
  }

  @override
  Future<void> markIncome(String origin, String id, String status) async {
    this.status = status;
  }
}

class CategoryTestOutbox extends TestOutbox implements CategoryLedgerOutbox {
  final feed = <int>[];

  @override
  Future<List<QueueRow>> dueForDesktop(
    String origin, {
    required bool includeCategorized,
    required bool includeCustom,
  }) async => [
    if (includeCustom && acknowledged.isEmpty)
      (
        id: eventId,
        payload: jsonEncode({
          'event_id': eventId,
          'category_id': 'groceries',
          'category_node_id': customNode,
        }),
        attempts: 0,
      ),
  ];

  @override
  Future<String?> cursorForFeed(String origin, int version) =>
      ledgerCursor('$origin/v$version');

  @override
  Future<void> applyExpensePage(
    String origin,
    int version,
    String? cursor,
    List<LedgerEntry> entries, {
    bool replace = false,
  }) {
    feed.add(version);
    return applyLedgerPage(
      '$origin/v$version',
      cursor,
      entries,
      replace: replace,
    );
  }
}

void main() {
  test(
    'custom expense stays queued on a legacy desktop and syncs unchanged through v2 when v3 is ready',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final outbox = CategoryTestOutbox();
      final endpoint = Uri.parse('http://127.0.0.1:${server.port}');
      var modern = false;
      final sent = <String>[];
      final cursors = <String?>[];
      server.listen((request) async {
        final response = request.response;
        switch (request.uri.path) {
          case '/health':
            response.write('{}');
          case '/v1/transactions':
            response.write(
              '{"records":[],"has_more":false,"next_cursor":"legacy"}',
            );
          case '/v3/transactions' when modern:
            cursors.add(request.uri.queryParameters['after']);
            response.write(
              jsonEncode({
                'database_id': 'baa8e34553df4284b70ffefbc5c53e7d',
                'records': [
                  {'kind': 'income'},
                  if (sent.isNotEmpty)
                    {
                      'kind': 'expense',
                      'event_id': eventId,
                      'transaction_id': transactionId,
                      'occurred_at': '2026-12-01T09:00:00Z',
                      'time_zone': 'Africa/Cairo',
                      'merchant': 'Synthetic grocery',
                      'amount_minor': 700,
                      'currency': 'EGP',
                      'category_id': 'groceries',
                      'category_node_id': customNode,
                      'source': 'manual_cash',
                      'status': 'confirmed',
                    },
                ],
                'has_more': false,
                'next_cursor': sent.isEmpty ? 'modern-first' : 'modern-next',
              }),
            );
          case '/v3/transactions':
            response.statusCode = 404;
          case '/v2/events':
            final body = await utf8.decoder.bind(request).join();
            expect(jsonDecode(body), {
              'event_id': eventId,
              'category_id': 'groceries',
              'category_node_id': customNode,
            });
            sent.add(body);
            response.statusCode = sent.length == 1 ? 503 : 200;
            response.write(
              jsonEncode({
                'event_id': eventId,
                'transaction_id': transactionId,
              }),
            );
          default:
            fail('Unexpected request ${request.uri}');
        }
        await response.close();
      });
      final sync = DesktopSync(outbox);
      await sync.run(endpoint, token);
      expect(sent, isEmpty);
      expect(outbox.failed, isEmpty);
      modern = true;
      await sync.run(endpoint, token);
      await sync.run(endpoint, token);
      expect(cursors, [null, 'modern-first']);
      expect(sent[0], sent[1]);
      expect(outbox.acknowledged.single, (eventId, transactionId));
      expect(outbox.cached[eventId]?.categoryNodeId, customNode);
    },
  );

  test(
    'syncs a source before income and replays the same saved event',
    () async {
      const sourceId = '33333333-3333-4333-8333-333333333333';
      const incomeId = '44444444-4444-4444-8444-444444444444';
      final payload = jsonEncode({
        'event_id': incomeId,
        'type': 'manual_income',
        'income_source_id': sourceId,
        'label': 'Synthetic pay',
        'time_zone': 'Africa/Cairo',
        'occurred_at': '2026-10-22T10:00:00Z',
        'currency': 'EGP',
        'amount_minor': 50000,
      });
      final store = TestIncomeStore(payload);
      final outbox = TestOutbox()..dueIds = [];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var created = 0;
      final attempts = <String>[];
      server.listen((request) async {
        final response = request.response;
        switch ((request.method, request.uri.path)) {
          case ('GET', '/health'):
            response.write('{}');
          case ('GET', '/v1/transactions'):
            response.write(
              '{"records":[],"next_cursor":null,"has_more":false}',
            );
          case ('GET', '/v1/income-sources'):
            response.write(
              jsonEncode({
                'records': [
                  if (created > 0)
                    {'source_id': sourceId, 'label': 'Synthetic salary'},
                ],
              }),
            );
          case ('PUT', '/v1/income-sources/$sourceId'):
            expect(jsonDecode(await utf8.decoder.bind(request).join()), {
              'label': 'Synthetic salary',
            });
            created++;
            response.statusCode = 201;
            response.write(
              jsonEncode({'source_id': sourceId, 'label': 'Synthetic salary'}),
            );
          case ('POST', '/v1/events'):
            expect(created, 1);
            attempts.add(await utf8.decoder.bind(request).join());
            response.statusCode = attempts.length == 1 ? 503 : 200;
            response.write(
              jsonEncode({
                'event_id': incomeId,
                'transaction_id': transactionId,
              }),
            );
          default:
            fail('Unexpected income path ${request.method} ${request.uri}');
        }
        await response.close();
      });
      final endpoint = Uri.parse('http://127.0.0.1:${server.port}');
      final worker = DesktopSync(outbox, income: store);
      await worker.run(endpoint, token);
      expect(store.status, 'queued');
      await worker.run(endpoint, token);
      expect(store.status, 'sent');
      expect(attempts, [payload, payload]);
      expect(store.sources[sourceId]?.label, 'Synthetic salary');
    },
  );

  test(
    'retry retains the stable event until a valid replay acknowledgement',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final received = <String>[];
      server.listen((request) async {
        if (request.uri.path == '/health') {
          request.response.write('{"status":"ok"}');
        } else if (request.uri.path == '/v1/transactions') {
          request.response.statusCode = 404;
        } else {
          expect(request.uri.path, '/v1/events');
          expect(request.method, 'POST');
          expect(
            request.headers.value(HttpHeaders.authorizationHeader),
            'Bearer $token',
          );
          final event = jsonDecode(await utf8.decoder.bind(request).join());
          received.add(event['event_id'] as String);
          request.response.write(
            jsonEncode({
              'event_id': received.length == 1 ? 'wrong' : eventId,
              'transaction_id': transactionId,
            }),
          );
        }
        await request.response.close();
      });

      final outbox = TestOutbox();
      final endpoint = Uri.parse('http://127.0.0.1:${server.port}');
      final worker = DesktopSync(outbox);
      final started = DateTime.now().millisecondsSinceEpoch;
      await worker.run(endpoint, token);
      expect(outbox.acknowledged, isEmpty);
      expect(outbox.allowedCategorized, isFalse);
      expect(outbox.failed.single.id, eventId);
      expect(outbox.failed.single.blocked, isFalse);
      expect(
        outbox.failed.single.retryAt,
        greaterThanOrEqualTo(started + 5000),
      );

      await worker.run(endpoint, token);
      expect(received, [eventId, eventId]);
      expect(outbox.acknowledged, [(eventId, transactionId)]);
    },
  );

  test(
    'a missing related record retries without blocking the rest of sync',
    () async {
      const otherId = '23e215b3-ea0e-4712-bfaf-7f8c6d12321c';
      const conflictingId = '38a5a026-b75c-4dd9-9c3b-d2658b4eb4ee';
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final outbox = TestOutbox()..dueIds = [eventId, otherId, conflictingId];
      final worker = DesktopSync(outbox);
      final endpoint = Uri.parse('http://127.0.0.1:${server.port}');
      final received = <String>[];
      var prerequisiteReady = false;

      server.listen((request) async {
        switch (request.uri.path) {
          case '/health':
            request.response.write('{"status":"ok"}');
          case '/v1/transactions':
            request.response.write(
              '{"records":[],"next_cursor":null,"has_more":false}',
            );
          case '/v1/events':
            final payload = jsonDecode(await utf8.decoder.bind(request).join());
            final id = payload['event_id'] as String;
            received.add(id);
            if (id == eventId && !prerequisiteReady) {
              request.response.statusCode = 409;
              request.response.write('{"error":"relation_not_ready"}');
            } else if (id == conflictingId) {
              request.response.statusCode = 409;
              request.response.write('{"error":"event_id_conflict"}');
            } else {
              request.response.statusCode = 201;
              request.response.write(
                jsonEncode({'event_id': id, 'transaction_id': transactionId}),
              );
            }
        }
        await request.response.close();
      });

      final started = DateTime.now().millisecondsSinceEpoch;
      await worker.run(endpoint, token);
      expect(received, [eventId, otherId, conflictingId]);
      expect(outbox.acknowledged, [(otherId, transactionId)]);
      expect(outbox.failed.first.id, eventId);
      expect(outbox.failed.first.blocked, isFalse);
      expect(outbox.failed.first.retryAt, greaterThanOrEqualTo(started + 5000));
      expect(outbox.failed.last, (
        id: conflictingId,
        retryAt: 0,
        blocked: true,
      ));

      prerequisiteReady = true;
      outbox.dueIds = [eventId];
      await worker.run(endpoint, token);
      expect(received.last, eventId);
      expect(outbox.acknowledged.last, (eventId, transactionId));
    },
  );

  test('ledger download uses bearer auth and a stable page cursor', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final endpoint = Uri.parse('http://127.0.0.1:${server.port}');
    final requested = <String?>[];
    final record = {
      'event_id': eventId,
      'transaction_id': transactionId,
      'occurred_at': '2026-11-30T09:00:00Z',
      'time_zone': ledgerTimeZone,
      'merchant': 'Synthetic store',
      'amount_minor': 29705,
      'currency': 'EGP',
      'category_id': 'groceries',
      'source': 'manual_cash',
      'status': 'confirmed',
    };
    server.listen((request) async {
      switch (request.uri.path) {
        case '/health':
          request.response.write('{"status":"ok"}');
        case '/v1/transactions':
          expect(request.method, 'GET');
          expect(
            request.headers.value(HttpHeaders.authorizationHeader),
            'Bearer $token',
          );
          final after = request.uri.queryParameters['after'];
          requested.add(after);
          if (after == 'stale') {
            request.response.statusCode = 409;
            request.response.write('{"error":"cursor_reset_required"}');
          } else {
            request.response.write(
              jsonEncode({
                'records': after == 'end' ? [] : [record],
                'next_cursor': after == null ? 'more' : 'end',
                'has_more': after == null,
              }),
            );
          }
        case '/v1/events':
          await request.drain<void>();
          request.response.write(
            jsonEncode({'event_id': eventId, 'transaction_id': transactionId}),
          );
      }
      await request.response.close();
    });
    final outbox = TestOutbox();
    outbox.checkpoints[endpoint.origin] = 'stale';
    outbox.cached['old'] = LedgerEntry.fromMap(record);
    final worker = DesktopSync(outbox);
    await worker.run(endpoint, token);
    await worker.run(endpoint, token);
    expect(requested, ['stale', null, 'more', 'end']);
    expect(outbox.replacements, [true, false]);
    expect(outbox.allowedCategorized, isTrue);
    expect(outbox.checkpoints, {endpoint.origin: 'end'});
    expect(outbox.cached.values.single.amountMinor, 29705);
    expect(outbox.cached.values.single.categoryId, 'groceries');
  });
}
