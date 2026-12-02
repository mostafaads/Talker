import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:talker/ledger.dart';
import 'package:talker/ledger_export_api.dart';

void main() {
  test(
    'downloads selected dates and format and rejects invalid responses',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final folder = await Directory.systemTemp.createTemp('talker-export-');
      addTearDown(() => folder.delete(recursive: true));
      final output = File('${folder.path}/export.part');
      const token = 'synthetic-export-token-aaaaaaaaaaaaaaaa';
      final payload = [0x50, 0x4b, 3, 4, 7, 9];
      var code = 200;
      var mime = LedgerExportFormat.xlsx.mime;
      server.listen((request) async {
        expect(request.method, 'GET');
        expect(request.uri.path, '/v1/ledger/export');
        expect(request.uri.queryParameters, {
          'format': 'xlsx',
          'start': '2026-11-30',
          'end': '2026-12-03',
        });
        expect(
          request.headers.value(HttpHeaders.authorizationHeader),
          'Bearer $token',
        );
        request.response.statusCode = code;
        request.response.headers.set(HttpHeaders.contentTypeHeader, mime);
        request.response.contentLength = payload.length;
        request.response.add(payload);
        await request.response.close();
      });
      final api = LedgerExportApi(
        Uri.parse('http://127.0.0.1:${server.port}'),
        token,
        debug: true,
      );
      final range = SpendingRange(
        DateTime.utc(2026, 11, 30),
        DateTime.utc(2026, 12, 3),
      );
      expect(
        LedgerExportFormat.xlsx.filename(range),
        'talker-ledger-2026-11-30-2026-12-03.xlsx',
      );
      await api.download(range, LedgerExportFormat.xlsx, output);
      expect(await output.readAsBytes(), payload);
      code = 413;
      await expectLater(
        api.download(range, LedgerExportFormat.xlsx, output),
        throwsA(
          isA<LedgerExportException>().having(
            (e) => e.message,
            'message',
            contains('shorter'),
          ),
        ),
      );
      code = 200;
      mime = 'text/html';
      await expectLater(
        api.download(range, LedgerExportFormat.xlsx, output),
        throwsA(
          isA<LedgerExportException>().having(
            (e) => e.message,
            'message',
            contains('format'),
          ),
        ),
      );
      expect(await output.readAsBytes(), payload);
    },
  );
}
