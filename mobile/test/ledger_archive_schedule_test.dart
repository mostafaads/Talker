import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker/archive_client.dart';
import 'package:talker/ledger_archive_schedule.dart';

class _LoopbackHttp extends HttpOverrides {}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'scheduled uploads respect the window and resume after desktop failure',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final temp = await Directory.systemTemp.createTemp('talker-schedule-');
        addTearDown(() => temp.delete(recursive: true));
        final source = await File(
          '${temp.path}/ledger.json',
        ).writeAsBytes([1, 2, 3, 4]);
        final manifest = ArchiveManifest(
          'd76ad980-8725-440e-8d27-aaab8b874111',
          'd76ad980-8725-440e-8d27-aaab8b874222',
          4,
          'a' * 64,
        );
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        const token = 'synthetic-ledger-test-token-aaaaaaaaaa';
        final endpoint = Uri.parse('http://127.0.0.1:${server.port}');
        var requests = 0;
        var available = false;
        server.listen((request) async {
          requests++;
          expect(
            request.headers.value(HttpHeaders.authorizationHeader),
            'Bearer $token',
          );
          final body = await request.fold<List<int>>(
            [],
            (all, part) => all..addAll(part),
          );
          const root = '/v1/ledger-archive/transfers';
          final path = '$root/${manifest.transferId}';
          final response = request.response;
          final data = <String, Object?>{};
          if (request.uri.path == root) {
            expect(jsonDecode(utf8.decode(body)), manifest.toJson());
            data['next_offset'] = 2;
          } else if (request.method == 'PATCH') {
            expect(request.uri.path, path);
            expect(request.uri.queryParameters['offset'], '2');
            expect(body, [3, 4]);
            response.statusCode = available ? 200 : 503;
            data['next_offset'] = 4;
          } else {
            expect(request.uri.path, '$path/finish');
            data['next_offset'] = 4;
            data['receipt'] = {
              'manifest': manifest.toJson(),
              'verified_at': '2026-12-03T21:01:00Z',
            };
          }
          response.write(jsonEncode(data));
          await response.close();
        });

        const channel = MethodChannel('test.talker/ledger-schedule');
        var now = DateTime.utc(2026, 12, 3, 20, 59);
        var optedIn = false;
        var current = true;
        var networkAllowed = false;
        var saved = false;
        final messenger = binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'archivePreferences':
              expect(call.arguments, {'origin': endpoint.origin});
              return {
                'automaticLedger': optedIn,
                'startMinute': 23 * 60,
                'endMinute': 2 * 60,
              };
            case 'backupNetworkAllowed':
              return networkAllowed;
            case 'pendingLedgerUpload':
              expect(call.arguments, {'origin': endpoint.origin});
              return saved
                  ? null
                  : {
                      'path': source.path,
                      'manifest': jsonEncode(manifest.toJson()),
                    };
            case 'saveLedgerWirelessReceipt':
              expect(call.arguments, {
                'origin': endpoint.origin,
                'transferId': manifest.transferId,
                'verifiedAt': '2026-12-03T21:01:00.000Z',
              });
              saved = true;
              return true;
            default:
              throw StateError(call.method);
          }
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        final schedule = LedgerArchiveSchedule(
          channel,
          now: () => now,
          syntheticLoopback: true,
        );
        Future<void> run() =>
            schedule.run(endpoint, token, connectionIsCurrent: () => current);

        await run(); // Disabled.
        optedIn = true;
        await run(); // Before the Cairo window.
        now = DateTime.utc(2026, 12, 3, 21);
        await run(); // Network disallowed.
        networkAllowed = true;
        current = false;
        await run(); // App no longer active.
        expect(requests, 0);

        current = true;
        await run(); // Desktop interrupted at its saved offset.
        expect(requests, 2);
        expect(saved, isFalse);
        now = now.add(const Duration(minutes: 1));
        await run(); // Backoff.
        expect(requests, 2);
        available = true;
        now = now.add(const Duration(minutes: 1));
        await run();
        expect(requests, 5);
        expect(saved, isTrue);
        await run(); // Already verified.
        expect(requests, 5);
        expect(await source.readAsBytes(), [1, 2, 3, 4]);
      }, _LoopbackHttp());
    },
  );
}
