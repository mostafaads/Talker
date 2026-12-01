import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'ledger.dart';
import 'sync.dart' show desktopEndpoint;

typedef BankAlertState = ({String status, List<String> matches});

class BankAlertError implements Exception {
  const BankAlertError(this.message, {this.reviewAgain = false});
  final String message;
  final bool reviewAgain;
}

class BankAlertApi {
  BankAlertApi(this.endpoint, this.token, {bool debug = false}) {
    if (desktopEndpoint(endpoint.toString(), debug: debug) == null ||
        !RegExp(r'^[!-~]{32,}$').hasMatch(token)) {
      throw const BankAlertError('Set the desktop URL and sync token in Sync.');
    }
  }
  final Uri endpoint;
  final String token;

  Future<void> submit(String id, Map candidate) async {
    final reply = await _request('PUT', '/v1/bank-alerts/$id', candidate);
    if (reply['evidence_id'] != id || reply['status'] != 'pending') {
      throw const FormatException('Invalid bank alert acknowledgement');
    }
  }

  Future<BankAlertState> load(String id) async {
    final reply = await _request('GET', '/v1/bank-alerts/$id');
    final status = reply['status'];
    final matches = reply['matches'];
    if (reply['evidence_id'] != id ||
        !const {'pending', 'linked', 'dismissed'}.contains(status) ||
        matches is! List ||
        matches.any(
          (value) => value is! String || !ledgerUuid.hasMatch(value),
        )) {
      throw const FormatException('Invalid bank alert review state');
    }
    return (status: status as String, matches: matches.cast<String>());
  }

  Future<String> decide(String id, Map body) async {
    final reply = await _request('PUT', '/v1/bank-alert-decisions/$id', body);
    final expected = body['action'] == 'link_existing' ? 'linked' : 'dismissed';
    if (reply['decision_id'] != id ||
        reply['evidence_id'] != body['evidence_id'] ||
        reply['transaction_id'] != body['transaction_id'] ||
        reply['status'] != expected) {
      throw const FormatException(
        'Invalid bank alert decision acknowledgement',
      );
    }
    return expected;
  }

  Future<Map> _request(String method, String path, [Map? body]) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    Future<Map> exchange() async {
      final request = await client.openUrl(method, endpoint.resolve(path));
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      if (body != null) {
        final bytes = utf8.encode(jsonEncode(body));
        request.headers.contentType = ContentType.json;
        request.contentLength = bytes.length;
        request.add(bytes);
      }
      final response = await request.close();
      final bytes = <int>[];
      await for (final chunk in response) {
        if (bytes.length + chunk.length > 8192) {
          throw const FormatException('Bank alert response is too large');
        }
        bytes.addAll(chunk);
      }
      final record = jsonDecode(utf8.decode(bytes));
      if (record is! Map) {
        throw const FormatException('Invalid bank alert reply');
      }
      if (response.statusCode == 200 || response.statusCode == 201) {
        return record;
      }
      throw switch ((response.statusCode, record['error'])) {
        (401, _) => const BankAlertError(
          'The desktop rejected the sync token.',
        ),
        (403, 'bank_source_not_allowed') => const BankAlertError(
          'This synthetic source is unavailable on the configured desktop.',
        ),
        (
          409,
          'bank_match_not_confirmed' ||
              'bank_alert_already_reviewed' ||
              'bank_reconciliation_required',
        ) =>
          const BankAlertError(
            'The alert changed on the desktop. Reload and review it again.',
            reviewAgain: true,
          ),
        (404, _) => const BankAlertError(
          'Bank-alert review is unavailable on this desktop.',
        ),
        _ => const BankAlertError(
          'The desktop could not complete the bank alert review.',
        ),
      };
    }

    try {
      return await exchange().timeout(const Duration(seconds: 8));
    } finally {
      client.close(force: true);
    }
  }
}
