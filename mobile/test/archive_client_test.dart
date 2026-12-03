import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:talker/archive_client.dart';
import 'package:talker/cash_flow.dart';

void main() {
  for (final payload in ArchivePayload.values) {
    test(
      'resumes ${payload.name} at its dedicated desktop checkpoint',
      () async {
        final folder = await Directory.systemTemp.createTemp('talker-archive-');
        addTearDown(() => folder.delete(recursive: true));
        const chunkSize = 1024 * 1024;
        final image = await File(
          '${folder.path}/synthetic.jpg',
        ).writeAsBytes(List<int>.filled(chunkSize + 3, 42));
        final manifest = ArchiveManifest(
          'd76ad980-8725-440e-8d27-aaab8b874111',
          'd76ad980-8725-440e-8d27-aaab8b874222',
          chunkSize + 3,
          List<String>.filled(64, 'a').join(),
        );
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        const token = 'synthetic-archive-token-aaaaaaaaaaaaaa';
        final endpoint = Uri.parse('http://127.0.0.1:${server.port}');
        const receiptTime = '2026-12-01T05:00:00Z';
        var offset = 0;
        var registrations = 0;
        var networkAllowed = true;
        var differentReceipt = true;
        final chunkOffsets = <int>[];
        server.listen((request) async {
          expect(
            request.headers.value(HttpHeaders.authorizationHeader),
            'Bearer $token',
          );
          final response = request.response;
          final text = <String, Object?>{};
          if (request.method == 'POST' && request.uri.path == payload.path) {
            final supplied = jsonDecode(
              await utf8.decoder.bind(request).join(),
            );
            expect(supplied, manifest.toJson());
            response.statusCode = registrations++ == 0 ? 201 : 200;
          } else if (request.method == 'PATCH') {
            expect(request.uri.path, '${payload.path}/${manifest.transferId}');
            final requested = int.parse(request.uri.queryParameters['offset']!);
            final buf = await request.fold<List<int>>(
              [],
              (all, part) => all..addAll(part),
            );
            expect(requested, offset);
            expect(buf, everyElement(42));
            chunkOffsets.add(requested);
            offset += buf.length;
            if (offset == chunkSize) networkAllowed = false;
          } else {
            expect(
              request.uri.path,
              '${payload.path}/${manifest.transferId}/finish',
            );
            expect(offset, manifest.bytes);
            text['receipt'] = {
              'manifest': {
                ...manifest.toJson(),
                if (differentReceipt) 'byte_count': manifest.bytes + 1,
              },
              'verified_at': receiptTime,
            };
          }
          text['next_offset'] = offset;
          response.write(jsonEncode(text));
          await response.close();
        });

        ArchiveClient client() => ArchiveClient(
          endpoint: endpoint,
          token: token,
          canTransfer: () async => networkAllowed,
          syntheticLoopback: true,
        );
        Future<DateTime> upload() => payload == ArchivePayload.receipt
            ? client().upload(image, manifest)
            : client().upload(image, manifest, payload: payload);
        await expectLater(upload(), throwsA(isA<ArchiveException>()));
        expect(chunkOffsets, [0]);
        networkAllowed = true;
        await expectLater(upload(), throwsA(isA<ArchiveException>()));
        expect(chunkOffsets, [0, chunkSize]);
        differentReceipt = false;
        expect(await upload(), DateTime.parse(receiptTime));
        expect(chunkOffsets, [0, chunkSize]);
        expect(registrations, 3);
        expect(await image.length(), manifest.bytes);
      },
    );
  }

  test('oversized ledger bundles stop before reading or connecting', () async {
    var checkedNetwork = false;
    final client = ArchiveClient(
      endpoint: Uri.parse('https://fixture.example.test'),
      token: 'synthetic-archive-token-aaaaaaaaaaaaaa',
      canTransfer: () async => checkedNetwork = true,
    );
    final manifest = ArchiveManifest(
      'd76ad980-8725-440e-8d27-aaab8b874111',
      'd76ad980-8725-440e-8d27-aaab8b874222',
      4 * 1024 * 1024 + 1,
      'a' * 64,
    );
    await expectLater(
      client.upload(
        File('unused-synthetic-ledger.json'),
        manifest,
        payload: ArchivePayload.ledgerBundle,
      ),
      throwsA(isA<ArchiveException>()),
    );
    expect(checkedNetwork, isFalse);
  });

  test(
    'ledger candidates must match the exact selected records and links',
    () async {
      const transaction = '6baf8223-2476-4533-8476-8351500451bf';
      const event = '349ba190-8a84-4cb0-bd72-97d4970c2d5e';
      const evidence = '4d9fc4a0-0eb1-4a9c-aa21-ca0980b53ddb';
      const token = 'synthetic-archive-token-aaaaaaaaaaaaaa';
      final local = CashFlowRecord.fromMap({
        'transaction_id': transaction,
        'event_id': event,
        'kind': 'expense',
        'label': 'Synthetic expense',
        'category_id': 'other',
        'occurred_at': '2026-07-23T21:15:00Z',
        'time_zone': 'Africa/Cairo',
        'status': 'confirmed',
        'currency': 'EGP',
        'amount_minor': 250,
      });
      final canonical = <String, Object>{
        'transaction_id': transaction,
        'event_id': event,
        'kind': 'expense',
        'amount_minor': 250,
        'currency': 'EGP',
        'cairo_date': '2026-07-24',
        'evidence_ids': [evidence],
      };
      List<Map<String, Object>> records = [canonical];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        expect(request.method, 'POST');
        expect(request.uri.path, '/v1/ledger-archive/candidates');
        expect(
          request.headers.value(HttpHeaders.authorizationHeader),
          'Bearer $token',
        );
        expect(jsonDecode(await utf8.decoder.bind(request).join()), {
          'transaction_ids': [transaction],
        });
        request.response.write(jsonEncode({'records': records}));
        await request.response.close();
      });
      final client = ArchiveClient(
        endpoint: Uri.parse('http://127.0.0.1:${server.port}'),
        token: token,
        canTransfer: () async => true,
        syntheticLoopback: true,
      );
      expect(jsonDecode(await client.loadLedgerArchiveRecords([local])), [
        canonical,
      ]);
      for (final invalid in <List<Map<String, Object>>>[
        [],
        [
          {...canonical, 'amount_minor': 999},
        ],
        [
          {
            ...canonical,
            'evidence_ids': [evidence, evidence],
          },
        ],
      ]) {
        records = invalid;
        await expectLater(
          client.loadLedgerArchiveRecords([local]),
          throwsA(isA<ArchiveException>()),
        );
      }
    },
  );
}
