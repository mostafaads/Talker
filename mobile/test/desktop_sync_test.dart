import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:talker/ledger.dart';
import 'package:talker/sync.dart';

const eventId = '3f2410b1-0a65-47dd-8ccf-e0ed8f0b8790';
const transactionId = '27a0d9b8-01ff-46af-97bc-fa41caced190';
const token = 'synthetic-test-token-aaaaaaaaaaaaaaaa';

class TestOutbox implements Outbox {
  final acknowledged = <(String, String)>[];
  final failed = <({String id, int retryAt, bool blocked})>[];
  final cached = <String, LedgerEntry>{};
  final checkpoints = <String, String?>{};
  final replacements = <bool>[];
  bool? allowedCategorized;

  @override
  Future<List<QueueRow>> due({bool includeCategorized = true}) async {
    allowedCategorized = includeCategorized;
    return [
      (id: eventId, payload: jsonEncode({'event_id': eventId}), attempts: 0),
    ];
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

void main() {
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
