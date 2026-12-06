import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'ledger.dart';
import 'sync.dart' show desktopEndpoint;

typedef BankAlertState = ({String status, List<String> matches});

typedef BankEnrollment = ({String status, String? sourceId, String? accountId});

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

  Future<void> requestEnrollment(String id, String provider) async {
    final reply = await _request('PUT', '/v1/bank-source-enrollments/$id', {
      'provider': provider,
      'channel': 'sms',
    });
    if (reply['enrollment_id'] != id || reply['status'] != 'pending') {
      throw const FormatException('Invalid source enrollment acknowledgement');
    }
  }

  Future<BankEnrollment> loadEnrollment(String id, String provider) async {
    final reply = await _request('GET', '/v1/bank-source-enrollments/$id');
    final status = reply['status'];
    final binding = reply['binding'];
    if (reply['enrollment_id'] != id ||
        reply['provider'] != provider ||
        reply['channel'] != 'sms' ||
        !const {'pending', 'active', 'revoked'}.contains(status) ||
        (status == 'active'
            ? binding is! Map ||
                  !_isUuid(binding['source_id']) ||
                  !_isUuid(binding['account_id'])
            : binding != null)) {
      throw const FormatException('Invalid source enrollment state');
    }
    return (
      status: status as String,
      sourceId: binding is Map ? binding['source_id'] as String : null,
      accountId: binding is Map ? binding['account_id'] as String : null,
    );
  }

  Future<String> reconcile(String id, Map body) async {
    final reply = await _request('PUT', '/v1/bank-reconciliation/$id', body);
    final transfer = body['action'] == 'confirm_transfer';
    final expected = transfer
        ? [body['debit_evidence_id'], body['credit_evidence_id']]
        : [body['evidence_id']];
    final evidence = reply['evidence_ids'];
    if (reply['decision_id'] != id ||
        reply['action'] != body['action'] ||
        reply['kind'] != (transfer ? 'transfer' : 'refund') ||
        !_isUuid(reply['transaction_id']) ||
        evidence is! List ||
        evidence.length != expected.length ||
        !expected.every(evidence.contains)) {
      throw const FormatException(
        'Invalid bank reconciliation acknowledgement',
      );
    }
    return reply['transaction_id'] as String;
  }

  bool _isUuid(Object? value) => value is String && ledgerUuid.hasMatch(value);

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
        (400, 'invalid_bank_reconciliation') ||
        (
          409,
          'bank_reconciliation_mismatch' ||
              'bank_reconciliation_ownership_unconfirmed' ||
              'bank_reconciliation_id_conflict',
        ) => const BankAlertError(
          'Check the original expense, the alert date, and the approved bank sources before trying again.',
          reviewAgain: true,
        ),
        (404, _) when path.startsWith('/v1/bank-source-enrollments/') =>
          const BankAlertError(
            'Bank source enrollment is unavailable. Check with the desktop.',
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
