import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:talker/archive_client.dart';
import 'package:talker/archive_retention.dart';
import 'package:talker/cash_flow.dart';
import 'package:talker/ledger_archive_execution.dart';
import 'package:talker/ledger_archive_schedule.dart';

void main() {
  late _LedgerTransferFixture fixture;

  setUp(() async {
    final scratch = await Directory.systemTemp.createTemp(
      'talker-ledger-test-',
    );
    addTearDown(() => scratch.delete(recursive: true));
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    fixture = _LedgerTransferFixture(
      server,
      File('${scratch.path}/ledger.json'),
    );
    await fixture.file.writeAsBytes(fixture.bytes);
  });

  test('the default-off policy opens no transport or source file', () async {
    fixture.preferences = _LedgerTransferFixture.wifiWindow;
    await fixture.file.delete();
    expect(await fixture.attempt(), isNull);
    expect(fixture.transportCount, 0);
    expect(fixture.requests, isEmpty);
  });

  test(
    'a policy change while opening the connection prevents dispatch',
    () async {
      fixture.onConnect = () => fixture.network = ArchiveNetwork.offline;
      expect(await fixture.attempt(), isNull);
      expect(fixture.transportCount, 1);
      expect(fixture.requests, isEmpty);
      expect(fixture.offset, 0);
    },
  );

  for (final change in ['window', 'opt-in', 'network']) {
    test(
      'a changed $change pauses after a committed chunk and resumes',
      () async {
        fixture.onChunk = () {
          switch (change) {
            case 'window':
              fixture.now = DateTime.utc(2026, 12, 14, 8);
            case 'opt-in':
              fixture.preferences = _LedgerTransferFixture.wifiWindow;
            case 'network':
              fixture.network = ArchiveNetwork.mobileData;
          }
        };

        expect(await fixture.attempt(), isNull);
        expect(fixture.requests, ['register', 'chunk:0']);
        expect(fixture.offset, _LedgerTransferFixture.chunkSize);
        expect(await fixture.attempt(), isNull);
        expect(fixture.requests, ['register', 'chunk:0']);
        expect(fixture.transportCount, 1);

        fixture.now = DateTime.utc(2026, 12, 15, 7, 15);
        fixture.preferences = _LedgerTransferFixture.enabledWifiWindow;
        fixture.network = ArchiveNetwork.wifi;
        fixture.onChunk = null;
        expect(await fixture.attempt(), fixture.verifiedAt);
        expect(fixture.requests, [
          'register',
          'chunk:0',
          'register',
          'chunk:${_LedgerTransferFixture.chunkSize}',
          'finish',
        ]);
        expect(fixture.transportCount, 2);
        expect(await fixture.file.readAsBytes(), fixture.bytes);
      },
    );
  }

  test('a closed window after the final chunk delays finish', () async {
    fixture.onChunk = () {
      if (fixture.offset == fixture.bytes.length) {
        fixture.now = DateTime.utc(2026, 12, 14, 8);
      }
    };
    expect(await fixture.attempt(), isNull);
    expect(fixture.requests, [
      'register',
      'chunk:0',
      'chunk:${_LedgerTransferFixture.chunkSize}',
    ]);
    expect(fixture.completed, isFalse);
    fixture.now = DateTime.utc(2026, 12, 15, 7, 15);
    expect(await fixture.attempt(), fixture.verifiedAt);
    expect(fixture.requests.skip(3), ['register', 'finish']);
  });

  test(
    'a completed response received while ineligible is recovered later',
    () async {
      fixture.onFinish = () => fixture.network = ArchiveNetwork.offline;
      expect(await fixture.attempt(), isNull);
      expect(fixture.completed, isTrue);
      expect(await fixture.attempt(), isNull);
      expect(fixture.requests.last, 'finish');

      fixture.network = ArchiveNetwork.wifi;
      expect(await fixture.attempt(), fixture.verifiedAt);
      expect(fixture.requests.where((step) => step == 'finish'), ['finish']);
      expect(fixture.requests.last, 'register');
    },
  );

  test('a mismatched receipt never reports completion', () async {
    fixture.corruptReceipt = true;
    await expectLater(fixture.attempt(), throwsA(isA<ArchiveException>()));
    expect(await fixture.file.readAsBytes(), fixture.bytes);
    fixture.corruptReceipt = false;
    expect(await fixture.attempt(), fixture.verifiedAt);
    expect(fixture.requests.last, 'register');
  });
}

class _LedgerTransferFixture {
  _LedgerTransferFixture(HttpServer server, this.file)
    : endpoint = Uri.parse('http://127.0.0.1:${server.port}') {
    server.listen(_respond);
  }

  static const chunkSize = 1024 * 1024;
  static const wifiWindow = ArchiveTransferPreferences(
    startMinute: 9 * 60,
    endMinute: 10 * 60,
  );
  static const enabledWifiWindow = ArchiveTransferPreferences(
    automatic: true,
    startMinute: 9 * 60,
    endMinute: 10 * 60,
  );
  static const token = 'synthetic-ledger-execution-token-aaaaaaaa';
  static const transaction = '6baf8223-2476-4533-8476-8351500451bf';
  static const route = '/v1/ledger-archive/transfers';

  final File file;
  final Uri endpoint;
  final bytes = List<int>.filled(chunkSize + 3, 42);
  final manifest = ArchiveManifest(
    'c9053222-2e2d-4b38-9a97-b949a29c6b56',
    'a509d15a-cd9d-4f96-aebf-7023be5ad455',
    chunkSize + 3,
    '05786527e400ba6003e647b5098f2e7457bb3b5a18277ebb0508523fd338baaf',
  );
  final row = CashFlowRecord.fromMap({
    'event_id': '349ba190-8a84-4cb0-bd72-97d4970c2d5e',
    'transaction_id': transaction,
    'kind': 'expense',
    'category_id': 'groceries',
    'status': 'confirmed',
    'label': 'Synthetic expense',
    'occurred_at': '2026-07-24T10:00:00Z',
    'time_zone': 'Africa/Cairo',
    'currency': 'EGP',
    'amount_minor': 2375,
  });
  late final bundle = StagedLedgerArchive(
    origin: endpoint.origin,
    manifest: manifest,
    transactionIds: [transaction],
  );
  final verifiedAt = DateTime.utc(2026, 12, 15, 7, 16);
  final requests = <String>[];
  var now = DateTime.utc(2026, 12, 14, 7, 59);
  var network = ArchiveNetwork.wifi;
  var preferences = enabledWifiWindow;
  var transportCount = 0;
  var offset = 0;
  var completed = false;
  var corruptReceipt = false;
  void Function()? onConnect;
  void Function()? onChunk;
  void Function()? onFinish;

  Future<DateTime?> attempt() => LedgerArchiveExecution(
    now: () => now,
    syntheticLoopback: true,
    createHttpClient: () {
      transportCount++;
      return HttpClient()
        ..connectionFactory = (uri, _, _) {
          onConnect?.call();
          return Socket.startConnect(InternetAddress.loopbackIPv4, uri.port);
        }
        ..findProxy = (_) => 'DIRECT';
    },
    readState: (origin) async {
      expect(origin, endpoint.origin);
      return (
        preferences: preferences,
        network: network,
        statement: (entries: [row], complete: true),
        pendingCategoryCorrections: <String>{},
      );
    },
  ).run(endpoint: endpoint, token: token, bundle: bundle, stagedFile: file);

  Future<void> _respond(HttpRequest request) async {
    expect(
      request.headers.value(HttpHeaders.authorizationHeader),
      'Bearer $token',
    );
    final response = request.response;
    if (request.method == 'POST' && request.uri.path == route) {
      expect(
        jsonDecode(await utf8.decoder.bind(request).join()),
        manifest.toJson(),
      );
      response.statusCode = requests.isEmpty ? 201 : 200;
      requests.add('register');
    } else if (request.method == 'PATCH') {
      expect(request.uri.path, '$route/${manifest.transferId}');
      expect(request.uri.queryParameters['offset'], '$offset');
      final start = offset;
      await for (final chunk in request) {
        expect(chunk, everyElement(42));
        offset += chunk.length;
      }
      expect(request.contentLength, offset - start);
      requests.add('chunk:$start');
      onChunk?.call();
    } else {
      expect(request.method, 'POST');
      expect(request.uri.path, '$route/${manifest.transferId}/finish');
      expect(offset, bytes.length);
      requests.add('finish');
      completed = true;
      onFinish?.call();
    }
    response.write(
      jsonEncode({
        'next_offset': offset,
        'receipt': completed
            ? {
                'manifest': {
                  ...manifest.toJson(),
                  if (corruptReceipt) 'sha256': 'b' * 64,
                },
                'verified_at': verifiedAt.toIso8601String(),
              }
            : null,
      }),
    );
    await response.close();
  }
}
