import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker/receipt_approval_sync.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  test(
    'approval precedes linking and a missing target retries the same decision',
    () async {
      const channel = MethodChannel('synthetic/receipt_approval');
      const evidenceId = '49b7fab0-a3c1-4b1c-b76c-2f7a60cdda8c';
      const decisionId = 'aabcc594-19da-4e3c-aca2-2cb32aa8d2b1';
      const transactionId = '7a46896c-b90d-46fa-9fb4-26b89bea6a21';
      const token = 'synthetic-receipt-token-aaaaaaaaaaaaaaaa';
      final candidate = jsonEncode({
        'approved': true,
        'candidate': {'evidence_id': evidenceId, 'source': 'camera_photo'},
      });
      final decision = jsonEncode({
        'decision_id': decisionId,
        'evidence_id': evidenceId,
        'transaction_id': transactionId,
        'action': 'link_existing',
        'decided_at': '2026-12-01T03:00:00Z',
      });
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final url = Uri.parse('http://127.0.0.1:${server.port}');
      final posts = <String>[];
      var targetReady = false;
      server.listen((request) async {
        final body = await utf8.decoder.bind(request).join();
        expect(
          request.headers.value(HttpHeaders.authorizationHeader),
          'Bearer $token',
        );
        posts.add(request.uri.path);
        final response = request.response;
        if (request.uri.path == '/v1/receipt-candidates') {
          expect(body, candidate);
          response.statusCode = targetReady ? 200 : 201;
          response.write(jsonEncode({'evidence_id': evidenceId}));
        } else {
          expect(request.uri.path, '/v1/receipt-decisions');
          expect(body, decision);
          response.statusCode = targetReady ? 201 : 404;
          response.write(
            jsonEncode(
              targetReady
                  ? {'decision_id': decisionId, 'transaction_id': transactionId}
                  : {'error': 'receipt_target_missing'},
            ),
          );
        }
        await response.close();
      });
      final states = <Map<Object?, Object?>>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments as Map<Object?, Object?>;
        expect(args['origin'], url.origin);
        if (call.method == 'dueApprovals') {
          return [
            {
              'id': evidenceId,
              'candidate': candidate,
              'decision': decision,
              'candidateSent':
                  states.isNotEmpty && states.last['candidateSent'] == true,
            },
          ];
        }
        expect(call.method, 'updateApproval');
        states.add(args);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      const worker = ReceiptApprovalSync(channel);
      await worker.run(url, token, syntheticLoopback: true);
      expect(posts, ['/v1/receipt-candidates', '/v1/receipt-decisions']);
      expect(states.first['candidateSent'], true);
      expect(states.last['candidateSent'], false);
      expect(states.last['state'], 'queued');
      expect(states.last['postpone'], true);

      targetReady = true;
      await worker.run(url, token, syntheticLoopback: true);
      expect(posts, [
        '/v1/receipt-candidates',
        '/v1/receipt-decisions',
        '/v1/receipt-candidates',
        '/v1/receipt-decisions',
      ]);
      expect(states.last['state'], 'sent');
      expect(states.last['postpone'], false);
    },
  );
}
