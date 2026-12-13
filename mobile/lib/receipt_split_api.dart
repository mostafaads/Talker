import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'ledger.dart';
import 'sync.dart' show desktopEndpoint;

typedef ReceiptAllocation = ({
  String category,
  String? node,
  String? subcategory,
  int minor,
});
typedef ReceiptSplitLookup = ({int version, ReceiptSplit? split});

Map<String, Object?> receiptAllocationJson(
  ReceiptAllocation allocation, {
  int version = 1,
}) => {
  'category_id': allocation.category,
  'subcategory_id': allocation.subcategory,
  'amount_minor': allocation.minor,
  if (version == 2) 'category_node_id': allocation.node,
};

class ReceiptSplit {
  const ReceiptSplit._(this.decision, this.evidence, this.allocations);

  factory ReceiptSplit.fromResponse(
    Map<String, dynamic> value,
    LedgerEntry expense, {
    int version = 1,
  }) {
    final decision = value['decision_id'];
    final evidence = value['evidence_id'];
    final rows = value['allocations'];
    if (decision is! String ||
        !ledgerUuid.hasMatch(decision) ||
        evidence is! String ||
        !ledgerUuid.hasMatch(evidence) ||
        value['transaction_id'] != expense.transactionId ||
        value['currency'] != expense.currency ||
        value['expense_total_minor'] != expense.amountMinor ||
        rows is! List ||
        rows.length < 2 ||
        rows.length > 100) {
      throw const FormatException('Invalid receipt split');
    }
    final allocations = List<ReceiptAllocation>.unmodifiable(
      rows.map((row) => _readAllocation(row, version)),
    );
    if (allocations
                .map((row) => row.node ?? (row.category, row.subcategory))
                .toSet()
                .length !=
            allocations.length ||
        allocations.fold<int>(0, (sum, row) => sum + row.minor) !=
            expense.amountMinor) {
      throw const FormatException('Invalid receipt split');
    }
    return ReceiptSplit._(decision, evidence, allocations);
  }

  final String decision;
  final String evidence;
  final List<ReceiptAllocation> allocations;

  static ReceiptAllocation _readAllocation(Object? value, int version) {
    if (value is! Map) {
      throw const FormatException('Invalid receipt allocation');
    }
    final category = value['category_id'];
    final subcategory = value['subcategory_id'];
    final node = value['category_node_id'];
    final amount = value['amount_minor'];
    if (category is! String ||
        !categories.containsKey(category) ||
        (subcategory != null &&
            (subcategory is! String ||
                subcategory.length > 64 ||
                !RegExp(
                  r'^[a-z0-9]+(?:_[a-z0-9]+)*$',
                ).hasMatch(subcategory))) ||
        (version == 2 && !value.containsKey('category_node_id')) ||
        (node != null &&
            (version != 2 ||
                node is! String ||
                !ledgerUuid.hasMatch(node) ||
                subcategory != null)) ||
        amount is! int ||
        amount <= 0) {
      throw const FormatException('Invalid receipt allocation');
    }
    return (
      category: category,
      node: node as String?,
      subcategory: subcategory as String?,
      minor: amount,
    );
  }
}

class ReceiptSplitError implements Exception {
  const ReceiptSplitError(
    this.message, {
    this.conflict = false,
    this.unavailable = false,
    this.categoryChanged = false,
  });
  final String message;
  final bool conflict;
  final bool unavailable;
  final bool categoryChanged;
}

class ReceiptSplitApi {
  ReceiptSplitApi(this.endpoint, this.token, {bool debug = false}) {
    if (desktopEndpoint(endpoint.toString(), debug: debug) == null ||
        !RegExp(r'^[!-~]{32,}$').hasMatch(token)) {
      throw const ReceiptSplitError('Enter your desktop sync token in Sync.');
    }
  }

  final Uri endpoint;
  final String token;

  Future<ReceiptSplitLookup> lookup(LedgerEntry expense) async {
    try {
      return (version: 2, split: await read(expense, version: 2));
    } on ReceiptSplitError catch (error) {
      if (!error.unavailable) rethrow;
      return (version: 1, split: await read(expense));
    }
  }

  Future<ReceiptSplit?> read(LedgerEntry expense, {int version = 1}) async {
    final result = await _request(
      'GET',
      '/v$version/receipt-spending-splits/${expense.transactionId}',
    );
    if (result == null) return null;
    return ReceiptSplit.fromResponse(result, expense, version: version);
  }

  Future<ReceiptSplit> approve(
    LedgerEntry expense,
    String decision,
    String payload, {
    int version = 1,
  }) async {
    final body = jsonDecode(payload) as Map;
    final result = await _request(
      'PUT',
      '/v$version/receipt-split-decisions/$decision',
      payload: payload,
    );
    final split = ReceiptSplit.fromResponse(result!, expense, version: version);
    final requested = (body['allocations'] as List)
        .map((row) => ReceiptSplit._readAllocation(row, version))
        .toList();
    if (split.decision != decision ||
        split.evidence != body['evidence_id'] ||
        split.allocations.length != requested.length ||
        Iterable<int>.generate(
          requested.length,
        ).any((i) => requested[i] != split.allocations[i])) {
      throw const FormatException('Unexpected split acknowledgement');
    }
    return split;
  }

  Future<Map<String, dynamic>?> _request(
    String method,
    String path, {
    String? payload,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    Future<Map<String, dynamic>?> send() async {
      final request = await client.openUrl(method, endpoint.resolve(path));
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      if (payload != null) {
        request.headers.contentType = ContentType.json;
        final bytes = utf8.encode(payload);
        request.contentLength = bytes.length;
        request.add(bytes);
      }
      final response = await request.close();
      final bytes = <int>[];
      await for (final chunk in response) {
        if (bytes.length + chunk.length > 32768) {
          throw const FormatException('Split response too large');
        }
        bytes.addAll(chunk);
      }
      Map<String, dynamic>? data;
      try {
        final parsed = jsonDecode(utf8.decode(bytes));
        if (parsed is Map<String, dynamic>) data = parsed;
      } on FormatException {
        // Older desktops can return a plain-text route error.
      }
      if (response.statusCode == 200 || response.statusCode == 201) {
        if (data == null) throw const FormatException('Invalid split response');
        return data;
      }
      final error = data?['error'];
      if (method == 'GET' &&
          response.statusCode == 404 &&
          error == 'receipt_split_not_found') {
        return null;
      }
      throw switch (response.statusCode) {
        401 => const ReceiptSplitError('The desktop rejected the sync token.'),
        404 || 409
            when const {
              'category_node_not_found',
              'category_node_archived',
              'category_node_fallback_mismatch',
            }.contains(error) =>
          const ReceiptSplitError(
            'A selected custom category changed. Choose an available category.',
            categoryChanged: true,
          ),
        404 when error == 'receipt_split_target_missing' =>
          const ReceiptSplitError(
            'The desktop could not find the linked receipt for this expense.',
          ),
        404 || 405 || 501 => const ReceiptSplitError(
          'This desktop does not support receipt splits.',
          unavailable: true,
        ),
        409 when error == 'receipt_split_requires_category_tree' =>
          const ReceiptSplitError(
            'This saved split uses custom categories that this view cannot display.',
          ),
        409 => const ReceiptSplitError(
          'The split changed on the desktop.',
          conflict: true,
        ),
        422 => const ReceiptSplitError(
          'The split no longer matches the confirmed expense.',
        ),
        _ => const ReceiptSplitError(
          'The desktop could not complete the receipt split. Try again.',
        ),
      };
    }

    try {
      return await send().timeout(const Duration(seconds: 8));
    } finally {
      client.close(force: true);
    }
  }
}
