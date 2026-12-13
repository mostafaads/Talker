import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'ledger.dart';
import 'sync.dart' show desktopEndpoint;

class ReceiptApprovalSync {
  const ReceiptApprovalSync(this.channel);
  final MethodChannel channel;

  Future<String> canonicalEvidence(
    Uri endpoint,
    String token,
    String approvedCandidate,
  ) async {
    if (desktopEndpoint(endpoint.toString(), debug: false) == null ||
        !RegExp(r'^[!-~]{32,}$').hasMatch(token)) {
      throw const FormatException('Set the desktop URL and sync token.');
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      return await _approveCandidate(
        client,
        endpoint,
        token,
        approvedCandidate,
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<String> _approveCandidate(
    HttpClient client,
    Uri endpoint,
    String token,
    String payload,
  ) async {
    final result = await _post(
      client,
      endpoint.resolve('/v1/receipt-candidates'),
      token,
      payload,
    );
    final evidence = result['evidence_id'];
    if (evidence is! String || !ledgerUuid.hasMatch(evidence)) {
      throw const FormatException('Missing receipt evidence acknowledgement');
    }
    return evidence;
  }

  Future<void> run(
    Uri endpoint,
    String token, {
    bool syntheticLoopback = false,
  }) async {
    if (desktopEndpoint(endpoint.toString(), debug: syntheticLoopback) ==
            null ||
        !RegExp(r'^[!-~]{32,}$').hasMatch(token)) {
      return;
    }
    final origin = endpoint.origin;
    final rows =
        await channel.invokeListMethod<Map<Object?, Object?>>('dueApprovals', {
          'origin': origin,
        }) ??
        [];
    if (rows.isEmpty) return;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      for (final row in rows) {
        final id = row['id'] as String;
        final decision = row['decision'] as String?;
        var sent = row['candidateSent'] == true;
        var state = 'queued';
        Future<void> save({required bool postpone}) =>
            channel.invokeMethod<void>('updateApproval', {
              'origin': origin,
              'id': id,
              'candidateSent': sent,
              'state': state,
              'postpone': postpone,
            });
        try {
          if (!sent) {
            await _approveCandidate(
              client,
              endpoint,
              token,
              row['candidate'] as String,
            );
            sent = true;
            if (decision != null) await save(postpone: false);
          }
          if (decision != null) {
            final expected = jsonDecode(decision) as Map;
            final ack = await _post(
              client,
              endpoint.resolve('/v1/receipt-decisions'),
              token,
              decision,
            );
            if (ack['decision_id'] != expected['decision_id'] ||
                ack['transaction_id'] != expected['transaction_id']) {
              throw const FormatException(
                'Mismatched receipt link acknowledgement',
              );
            }
          }
          state = 'sent';
        } on _ReceiptRejected catch (error) {
          if (error.missingTarget) sent = false;
          if (error.permanent) state = 'blocked';
        } on IOException {
          return;
        } on TimeoutException {
          return;
        } on FormatException {
          // Leave the exact saved payload queued when the acknowledgement is ambiguous.
        }
        await save(postpone: state == 'queued');
      }
    } finally {
      client.close(force: true);
    }
  }

  Future<Map> _post(
    HttpClient client,
    Uri url,
    String token,
    String payload,
  ) async {
    Future<Map> send() async {
      final request = await client.postUrl(url);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      request.headers.contentType = ContentType.json;
      final encoded = utf8.encode(payload);
      request.contentLength = encoded.length;
      request.add(encoded);
      final response = await request.close();
      final bytes = <int>[];
      await for (final chunk in response) {
        if (bytes.length + chunk.length > 4096) {
          throw const FormatException('Receipt acknowledgement is too large');
        }
        bytes.addAll(chunk);
      }
      final parsed = jsonDecode(utf8.decode(bytes));
      if (parsed is! Map) {
        throw const FormatException('Invalid receipt acknowledgement');
      }
      if (response.statusCode == 200 || response.statusCode == 201) {
        return parsed;
      }
      final status = response.statusCode;
      throw _ReceiptRejected(
        permanent: [400, 409, 413, 415, 422].contains(status),
        missingTarget:
            status == 404 && parsed['error'] == 'receipt_target_missing',
      );
    }

    return send().timeout(const Duration(seconds: 8));
  }
}

class _ReceiptRejected implements Exception {
  const _ReceiptRejected({
    required this.permanent,
    required this.missingTarget,
  });
  final bool permanent;
  final bool missingTarget;
}
