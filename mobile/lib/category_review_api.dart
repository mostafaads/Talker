import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'ledger.dart';
import 'sync.dart' show desktopEndpoint;

typedef CategorySuggestion = ({String categoryId, String ruleVersion});
typedef CategoryState = ({
  String categoryId,
  String? revision,
  String? undoId,
  CategorySuggestion? suggestion,
});

class CategoryRequestError implements Exception {
  const CategoryRequestError(this.message, {this.reload = false});
  final String message;
  final bool reload;
}

class CategoryReviewApi {
  CategoryReviewApi(this.endpoint, this.token, {bool debug = false}) {
    if (desktopEndpoint(endpoint.toString(), debug: debug) == null ||
        !RegExp(r'^[!-~]{32,}$').hasMatch(token)) {
      throw const CategoryRequestError(
        'Set the desktop URL and sync token in Sync.',
      );
    }
  }

  final Uri endpoint;
  final String token;

  Future<CategoryState> load(String transactionId) async {
    final body = await _request(
      'GET',
      '/v1/transactions/$transactionId/category-review',
    );
    final category = body['category_id'];
    if (body['transaction_id'] != transactionId || category is! String) {
      throw const FormatException('Invalid category state');
    }
    String? optionalId(Object? value) {
      if (value == null) return null;
      if (value is! String || !ledgerUuid.hasMatch(value)) {
        throw const FormatException('Invalid category revision');
      }
      return value;
    }

    final raw = body['suggestion'];
    CategorySuggestion? suggestion;
    if (raw != null) {
      if (raw is! Map || raw['category_id'] is! String) {
        throw const FormatException('Invalid category suggestion');
      }
      final rule = optionalId(raw['rule_version']);
      if (rule == null) {
        throw const FormatException('Missing suggestion revision');
      }
      suggestion = (
        categoryId: raw['category_id'] as String,
        ruleVersion: rule,
      );
    }
    return (
      categoryId: category,
      revision: optionalId(body['revision']),
      undoId: optionalId(body['undo_decision_id']),
      suggestion: suggestion,
    );
  }

  Future<void> send(String id, String payload) async {
    if (!ledgerUuid.hasMatch(id)) {
      throw const FormatException('Invalid category decision ID');
    }
    final decision = jsonDecode(payload) as Map;
    final ack = await _request('PUT', '/v1/category-decisions/$id', payload);
    if (ack['decision_id'] != id ||
        ack['transaction_id'] != decision['transaction_id'] ||
        ack['action'] != decision['action'] ||
        ack['revision'] != id ||
        ack['category_id'] is! String) {
      throw const FormatException('Invalid category decision acknowledgement');
    }
  }

  Future<Map> _request(String method, String route, [String? payload]) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    Future<Map> exchange() async {
      final request = await client.openUrl(method, endpoint.resolve(route));
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      if (payload != null) {
        final encoded = utf8.encode(payload);
        request.headers.contentType = ContentType.json;
        request.contentLength = encoded.length;
        request.add(encoded);
      }
      final response = await request.close();
      final bytes = <int>[];
      await for (final part in response) {
        if (bytes.length + part.length > 4096) {
          throw const FormatException('Category response is too large');
        }
        bytes.addAll(part);
      }
      final value = jsonDecode(utf8.decode(bytes));
      if (value is! Map) {
        throw const FormatException('Invalid category response');
      }
      if (response.statusCode == 200 || response.statusCode == 201) {
        return value;
      }
      final status = response.statusCode;
      throw switch ((status, value['error'])) {
        (401, _) => const CategoryRequestError(
          'The desktop rejected the sync token.',
        ),
        (
          409,
          'category_revision_conflict' ||
              'category_suggestion_changed' ||
              'category_undo_unavailable' ||
              'category_decision_id_conflict',
        ) =>
          const CategoryRequestError(
            'The desktop category changed. Review the latest details and choose again.',
            reload: true,
          ),
        (400, 'invalid_category_decision') => const CategoryRequestError(
          'The desktop rejected that category decision. Review the latest details.',
          reload: true,
        ),
        (404, 'transaction_not_found') => const CategoryRequestError(
          'This expense is unavailable on this desktop.',
          reload: true,
        ),
        (404, _) => const CategoryRequestError(
          'Category review is unavailable on this desktop.',
        ),
        _ => const CategoryRequestError(
          'The desktop could not complete category review. Try again.',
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
