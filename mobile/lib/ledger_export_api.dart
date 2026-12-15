import 'dart:async';
import 'dart:io';

import 'ledger.dart';
import 'sync.dart' show desktopEndpoint;

enum LedgerExportFormat {
  csv('CSV', 'text/csv'),
  json('JSON', 'application/json'),
  xlsx(
    'Excel (.xlsx)',
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  );

  const LedgerExportFormat(this.label, this.mime);
  final String label;
  final String mime;

  String filename(SpendingRange range) =>
      'talker-ledger-${_date(range.start)}-${_date(range.end)}.$name';
}

String _date(DateTime date) => date.toIso8601String().substring(0, 10);

class LedgerExportException implements Exception {
  const LedgerExportException(this.message);
  final String message;
}

class LedgerExportApi {
  LedgerExportApi(this.endpoint, this.token, {bool debug = false}) {
    if (desktopEndpoint(endpoint.toString(), debug: debug) == null ||
        !RegExp(r'^[!-~]{32,}$').hasMatch(token)) {
      throw const LedgerExportException(
        'Set the desktop URL and sync token in Sync.',
      );
    }
  }

  final Uri endpoint;
  final String token;
  static const maxBytes = 32 * 1024 * 1024;

  Future<void> download(
    SpendingRange range,
    LedgerExportFormat format,
    File target,
  ) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    Future<void> transfer() async {
      final uri = endpoint
          .resolve('/v1/ledger/export')
          .replace(
            queryParameters: {
              'format': format.name,
              'start': _date(range.start),
              'end': _date(range.end),
            },
          );
      final request = await client.getUrl(uri);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      final response = await request.close();
      if (response.statusCode != 200) {
        throw LedgerExportException(switch (response.statusCode) {
          400 => 'The desktop rejected the selected dates or format.',
          401 => 'The desktop rejected the sync token.',
          404 => 'Ledger export is unavailable on this desktop.',
          413 => 'Choose a shorter date range for this export.',
          _ => 'Could not download the ledger export. Try again.',
        });
      }
      if (response.headers.contentType?.mimeType != format.mime) {
        throw const LedgerExportException(
          'The desktop returned a different export format.',
        );
      }
      if (response.contentLength > maxBytes) {
        throw const LedgerExportException(
          'Choose a shorter date range for this export.',
        );
      }
      var received = 0;
      final file = await target.open(mode: FileMode.write);
      try {
        await for (final chunk in response) {
          received += chunk.length;
          if (received > maxBytes) {
            throw const LedgerExportException(
              'Choose a shorter date range for this export.',
            );
          }
          await file.writeFrom(chunk);
        }
        if (received == 0 ||
            (response.contentLength >= 0 &&
                response.contentLength != received)) {
          throw const LedgerExportException(
            'The export download was incomplete.',
          );
        }
        await file.flush();
      } finally {
        await file.close();
      }
    }

    try {
      await transfer().timeout(const Duration(seconds: 40));
    } finally {
      client.close(force: true);
    }
  }
}
