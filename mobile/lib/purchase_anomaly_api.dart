import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'ledger.dart';
import 'sync.dart' show desktopEndpoint;

enum PurchaseAnomalyReason { repeatedAmount, highFrequency }

typedef PurchaseAnomaly = ({
  PurchaseAnomalyReason reason,
  List<String> purchases,
});

class PurchaseAnomalyApi {
  const PurchaseAnomalyApi(this.endpoint, this.token, {this.debug = false});

  final Uri endpoint;
  final String token;
  final bool debug;

  /// A null result means this desktop could not provide advisory review.
  Future<List<PurchaseAnomaly>?> load(String transactionId) async {
    if (desktopEndpoint(endpoint.toString(), debug: debug) == null ||
        !RegExp(r'^[!-~]{32,}$').hasMatch(token) ||
        !ledgerUuid.hasMatch(transactionId)) {
      return null;
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    Future<List<PurchaseAnomaly>?> fetch() async {
      final request = await client.getUrl(
        endpoint.resolve(
          '/v1/transactions/$transactionId/purchase-anomaly-review',
        ),
      );
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) return null;
      final bytes = <int>[];
      await for (final chunk in response) {
        if (bytes.length + chunk.length > 1024 * 1024) return null;
        bytes.addAll(chunk);
      }
      return _parse(jsonDecode(utf8.decode(bytes)), transactionId);
    }

    try {
      return await fetch().timeout(const Duration(seconds: 10));
    } on Exception {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  List<PurchaseAnomaly>? _parse(Object? body, String transactionId) {
    if (body is! Map ||
        body.length != 2 ||
        body['transaction_id'] != transactionId ||
        body['anomalies'] is! List) {
      return null;
    }
    final result = <PurchaseAnomaly>[];
    for (final hint in body['anomalies'] as List) {
      if (hint is! Map ||
          hint.length != 2 ||
          hint['transaction_ids'] is! List) {
        return null;
      }
      final reason = switch (hint['reason']) {
        'repeated_amount' => PurchaseAnomalyReason.repeatedAmount,
        'high_frequency' => PurchaseAnomalyReason.highFrequency,
        _ => null,
      };
      final ids = hint['transaction_ids'] as List;
      if (reason == null ||
          (result.isNotEmpty && result.last.reason.index >= reason.index) ||
          ids.isEmpty ||
          ids.last != transactionId ||
          ids.any((id) => id is! String || !ledgerUuid.hasMatch(id)) ||
          ids.toSet().length != ids.length) {
        return null;
      }
      result.add((reason: reason, purchases: List<String>.unmodifiable(ids)));
    }
    return result;
  }
}
