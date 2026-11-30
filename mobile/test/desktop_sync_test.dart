import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:talker/sync.dart';

const eventId = '3f2410b1-0a65-47dd-8ccf-e0ed8f0b8790';
const transactionId = '27a0d9b8-01ff-46af-97bc-fa41caced190';
const token = 'synthetic-test-token-aaaaaaaaaaaaaaaa';

class TestOutbox implements Outbox {
  final acknowledged = <String>[];
  final failed = <({String id, int retryAt, bool blocked})>[];

  @override
  Future<List<QueueRow>> due() async => [
    (id: eventId, payload: jsonEncode({'event_id': eventId}), attempts: 0),
  ];

  @override
  Future<void> acknowledge(String id) async => acknowledged.add(id);

  @override
  Future<void> fail(String id, int retryAt, String error, bool blocked) async =>
      failed.add((id: id, retryAt: retryAt, blocked: blocked));

  @override
  Future<void> enqueue(String merchant, int amount) =>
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
      expect(outbox.failed.single.id, eventId);
      expect(outbox.failed.single.blocked, isFalse);
      expect(
        outbox.failed.single.retryAt,
        greaterThanOrEqualTo(started + 5000),
      );

      await worker.run(endpoint, token);
      expect(received, [eventId, eventId]);
      expect(outbox.acknowledged, [eventId]);
    },
  );
}
