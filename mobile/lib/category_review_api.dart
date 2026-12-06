import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'ledger.dart';
import 'sync.dart' show desktopEndpoint;

typedef CategorySuggestion = ({String categoryId, String ruleVersion});
typedef CategoryState = ({
  String categoryId,
  String? categoryNodeId,
  int version,
  String? revision,
  String? undoId,
  CategorySuggestion? suggestion,
});

class CategoryRequestError implements Exception {
  const CategoryRequestError(
    this.message, {
    this.reload = false,
    this.unsupported = false,
  });
  final String message;
  final bool reload;
  final bool unsupported;
}

class CategoryReviewApi {
  CategoryReviewApi(
    this.endpoint,
    this.token, {
    bool debug = false,
    this.categoryAware = false,
  }) {
    if (desktopEndpoint(endpoint.toString(), debug: debug) == null ||
        !RegExp(r'^[!-~]{32,}$').hasMatch(token)) {
      throw const CategoryRequestError(
        'Set the desktop URL and sync token in Sync.',
      );
    }
  }

  final Uri endpoint;
  final String token;
  final bool categoryAware;

  Future<CategoryState> load(String transactionId) async {
    var version = categoryAware ? 2 : 1;
    final Map body;
    Future<Map> read(int version) => _request(
      'GET',
      '/v$version/transactions/$transactionId/category-review',
    );
    if (version == 2) {
      Map? modern;
      try {
        modern = await read(2);
      } on CategoryRequestError catch (error) {
        if (!error.unsupported) rethrow;
        version = 1;
      }
      body = modern ?? await read(1);
    } else {
      body = await read(1);
    }
    final category = body['category_id'];
    if (body['transaction_id'] != transactionId ||
        category is! String ||
        (version == 2 && !body.containsKey('category_node_id'))) {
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
      categoryNodeId: version == 2
          ? optionalId(body['category_node_id'])
          : null,
      version: version,
      revision: optionalId(body['revision']),
      undoId: optionalId(body['undo_decision_id']),
      suggestion: suggestion,
    );
  }

  Future<void> send(String id, String payload, {int version = 1}) async {
    if (!ledgerUuid.hasMatch(id) || (version != 1 && version != 2)) {
      throw const FormatException('Invalid category decision ID');
    }
    final decision = jsonDecode(payload) as Map;
    final ack = await _request(
      'PUT',
      '/v$version/category-decisions/$id',
      payload,
    );
    if (ack['decision_id'] != id ||
        ack['transaction_id'] != decision['transaction_id'] ||
        ack['action'] != decision['action'] ||
        ack['revision'] != id ||
        ack['category_id'] is! String) {
      throw const FormatException('Invalid category decision acknowledgement');
    }
    if (version == 2) {
      final node = ack['category_node_id'];
      if (!ack.containsKey('category_node_id') ||
          (node != null && (node is! String || !ledgerUuid.hasMatch(node))) ||
          (decision['action'] == 'correct' &&
              (node != decision['category_node_id'] ||
                  ack['category_id'] != decision['category_id']))) {
        throw const FormatException(
          'Invalid category assignment acknowledgement',
        );
      }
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
      final status = response.statusCode;
      Object? value;
      try {
        value = jsonDecode(utf8.decode(bytes));
      } on FormatException {
        if (status != 404) rethrow;
      }
      if (status == 404 && (value is! Map || value['error'] == 'not_found')) {
        throw const CategoryRequestError(
          'Category review is unavailable on this desktop.',
          unsupported: true,
        );
      }
      if (value is! Map) {
        throw const FormatException('Invalid category response');
      }
      if (response.statusCode == 200 || response.statusCode == 201) {
        return value;
      }
      throw switch ((status, value['error'])) {
        (401, _) => const CategoryRequestError(
          'The desktop rejected the sync token.',
        ),
        (
          409,
          'category_revision_conflict' ||
              'category_suggestion_changed' ||
              'category_undo_unavailable' ||
              'category_decision_id_conflict' ||
              'category_node_archived' ||
              'category_node_fallback_mismatch',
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
        (404, 'category_node_not_found') => const CategoryRequestError(
          'That custom category is unavailable.',
          reload: true,
        ),
        (404, _) => const CategoryRequestError(
          'Category review is unavailable on this desktop.',
          unsupported: true,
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
