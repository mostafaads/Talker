import 'dart:convert';
import 'dart:io';

import 'ledger.dart';
import 'sync.dart' show desktopEndpoint;

typedef ReceiptAnalysisSegment = ({String id, String view, String text});
typedef ReceiptAnalysisItem = ({
  String description,
  String? barcode,
  int? amount,
  String? category,
  String? subcategory,
});
typedef ReceiptCategoryIdentity = ({
  String? barcode,
  String? product,
  String? merchant,
});
typedef ReceiptCategoryHint = ({
  String status,
  String? category,
  String? node,
  String? label,
});
typedef ReceiptCategorySelection = ({String fallback, String? node});
typedef ReceiptLearningState = ({
  Map<String, String> item,
  String? revision,
  String? rule,
  String? category,
  String? node,
  int version,
});
const _rejectedCategoryIdentity = Object();
typedef ReceiptViewSuggestion = ({int photo, String? view});
typedef ReceiptAnalysisDraft = ({
  String? currency,
  int? total,
  int? remainder,
  List<ReceiptAnalysisItem> items,
  List<String> issues,
  List<ReceiptViewSuggestion> views,
  List<List<({String action, int amount})>> corrections,
});

final _privateLine = RegExp(
  r'^\s*(?:card\s*(?:number|no\.?|ending|last\s*4|holder)|'
  r'(?:credit|debit)\s+card|account\s*(?:number|no\.?)?|'
  r'customer\s*(?:id|number|name)|(?:auth(?:orization)?|approval)\s*(?:code|no\.?|number)?|'
  r'transaction\s*(?:id|reference)|iban|pan|cvv|phone|mobile|email|'
  r'رقم\s*(?:البطاق[هة]|الحساب|الهاتف|المحمول)|رمز\s*(?:التحقق|التفويض))(?=\s|[:#.-]|$)',
  caseSensitive: false,
);
final _contact = RegExp(r'[\w.+-]+@[\w.-]+\.[a-z]{2,}', caseSensitive: false);
final _longNumber = RegExp(
  r'(?<![0-9٠-٩۰-۹])(?:[0-9٠-٩۰-۹][ -]?){10,}[0-9٠-٩۰-۹](?![0-9٠-٩۰-۹])',
);
final _barcode = RegExp(r'\[barcode: ([0-9]{8}|[0-9]{12,14})\]');

String redactReceiptText(String text) => text
    .split('\n')
    .where((line) => !_privateLine.hasMatch(line))
    .map((line) {
      final codes = <String>[];
      final protected = line.replaceAllMapped(_barcode, (match) {
        if (!_validBarcode(match[1]!)) return '[REDACTED]';
        codes.add(match[0]!);
        return '\u001f';
      });
      var clean = protected
          .replaceAll(_contact, '[REDACTED]')
          .replaceAll(_longNumber, '[REDACTED]');
      for (final code in codes) {
        clean = clean.replaceFirst('\u001f', code);
      }
      return clean;
    })
    .join('\n')
    .trim();

bool _validBarcode(String value) {
  var sum = 0;
  for (var offset = 0; offset < value.length; offset++) {
    final digit = value.codeUnitAt(value.length - 1 - offset) - 48;
    sum += digit * (offset.isOdd ? 3 : 1);
  }
  return sum % 10 == 0;
}

final _merchantHeading = RegExp(
  r'^\s*(?:merchant|المتجر)\s*:\s*(.+)$',
  caseSensitive: false,
);

String? _categoryLabelText(String input) {
  final label = input.trim();
  return label.isNotEmpty &&
          label.runes.length <= 120 &&
          !RegExp(r'[\x00-\x1f\[\]@\\]|://').hasMatch(label) &&
          redactReceiptText(label) == label
      ? label
      : null;
}

String? approvedReceiptMerchant(List<ReceiptAnalysisSegment> segments) {
  final labels = <String>{};
  for (final segment in segments) {
    for (final line in segment.text.split('\n')) {
      final heading = _merchantHeading.firstMatch(line);
      if (heading == null) continue;
      final label = _categoryLabelText(heading[1]!);
      if (label == null) return null;
      labels.add(label.replaceAll(RegExp(r'\s+'), ' ').toLowerCase());
    }
  }
  return labels.length == 1 ? labels.single : null;
}

ReceiptCategoryIdentity? receiptCategoryIdentity(
  ReceiptAnalysisItem item, {
  String? merchant,
}) {
  final wording = _categoryLabelText(item.description);
  if (item.barcode == null && wording == null) return null;
  return (
    barcode: item.barcode,
    product: wording,
    merchant: wording == null ? null : merchant,
  );
}

class ReceiptAnalysisException implements Exception {
  const ReceiptAnalysisException(this.message, {this.status});
  final String message;
  final int? status;
}

class ReceiptAnalysisApi {
  ReceiptAnalysisApi(
    this.endpoint,
    this.token, {
    bool debug = false,
    this.categoryAware = false,
  }) {
    if (desktopEndpoint(endpoint.toString(), debug: debug) == null ||
        !RegExp(r'^[!-~]{32,}$').hasMatch(token)) {
      throw const ReceiptAnalysisException(
        'Set your desktop URL and sync token in Sync.',
      );
    }
  }

  final Uri endpoint;
  final String token;
  final bool categoryAware;
  final _legacyRoutes = <String>{};
  static const maxSegments = 12;

  Future<ReceiptAnalysisDraft> analyze({
    required String session,
    required String source,
    required List<ReceiptAnalysisSegment> segments,
    Future<void> Function()? beforeSend,
  }) async {
    if (!ledgerUuid.hasMatch(session) ||
        !const {'camera_photo', 'screenshot'}.contains(source) ||
        segments.isEmpty ||
        segments.length > maxSegments ||
        segments.map((segment) => segment.id).toSet().length !=
            segments.length) {
      throw const ReceiptAnalysisException(
        'Choose one receipt with up to 12 photos.',
      );
    }
    for (final segment in segments) {
      if (!ledgerUuid.hasMatch(segment.id) ||
          !const {'auto', 'wide', 'close'}.contains(segment.view) ||
          segment.text.isEmpty ||
          utf8.encode(segment.text).length > 32 * 1024 ||
          '\n'.allMatches(segment.text).length >= 200 ||
          redactReceiptText(segment.text) != segment.text) {
        throw const ReceiptAnalysisException(
          'Review the redacted text for each photo before sending.',
        );
      }
    }
    final bytes = utf8.encode(
      jsonEncode({
        'redacted': true,
        'session': {
          'schema_version': 1,
          'approved': true,
          'session_id': session,
          'source': source,
          'expected_segments': segments.length,
          'segments': [
            for (final (index, segment) in segments.indexed)
              {
                'segment_id': segment.id,
                'ordinal': index + 1,
                'view': segment.view,
                'start_row': null,
                'text': segment.text,
              },
          ],
        },
      }),
    );
    if (bytes.length > 128 * 1024) {
      throw const ReceiptAnalysisException(
        'Shorten the text or split the receipt before sending.',
      );
    }
    await beforeSend?.call();
    final reply = await _post(
      '/v1/receipt-sessions/analyze',
      bytes,
      onError: (status) => switch (status) {
        401 => 'The desktop rejected the sync token.',
        404 => 'Receipt analysis is unavailable on this desktop.',
        400 || 413 => 'The desktop could not accept this receipt selection.',
        _ => 'The desktop could not analyze this receipt. You can try again.',
      },
    );
    return _readDraft(reply, session, source, segments);
  }

  Future<ReceiptCategoryHint?> suggestCategory(
    ReceiptCategoryIdentity identity,
    String? currency,
  ) async {
    final (reply, version) = await _categoryLookup(
      'receipt-item-category-suggestions',
      {
        'item': {
          if (identity.barcode case final barcode?) 'barcode': barcode,
          if (identity.product case final product?) 'product': product,
          if (identity.merchant case final merchant?) 'merchant': merchant,
        },
        if (currency != null) 'currency': currency,
      },
      'Category suggestions are temporarily unavailable.',
    );
    if (reply == null) return null;
    if (identical(reply, _rejectedCategoryIdentity)) {
      return (
        status: 'product_unidentified',
        category: null,
        node: null,
        label: null,
      );
    }
    const invalid = FormatException('Invalid desktop category suggestion');
    if (reply is! Map || reply['currency'] != currency) throw invalid;
    final status = reply['status'];
    final suggestion = reply['suggestion'];
    final label = reply['proposed_label'];
    switch (status) {
      case 'suggested':
        if (suggestion is! Map ||
            !categories.containsKey(suggestion['category_id']) ||
            label != null) {
          throw invalid;
        }
        return (
          status: 'suggested',
          category: suggestion['category_id'] as String,
          node: _suggestionNode(suggestion, version),
          label: null,
        );
      case 'product_ambiguous':
      case 'product_unidentified':
      case 'category_gap':
        if (suggestion != null ||
            (label != null && (status != 'category_gap' || label is! String))) {
          throw invalid;
        }
        return (
          status: status as String,
          category: null,
          node: null,
          label: label as String?,
        );
      default:
        throw invalid;
    }
  }

  Future<ReceiptLearningState?> readLearning(
    ReceiptCategoryIdentity identity,
  ) async {
    final candidates = [
      if (identity.barcode case final barcode?) {'barcode': barcode},
      if (identity.merchant != null && identity.product != null)
        {'merchant': identity.merchant!, 'product': identity.product!},
    ];
    ReceiptLearningState? first;
    for (final item in candidates) {
      final (reply, version) = await _categoryLookup(
        'receipt-item-suggestions',
        {'item': item},
        'Could not check saved categories on the desktop.',
      );
      if (reply == null) return null;
      if (identical(reply, _rejectedCategoryIdentity)) continue;
      final state = _learningState(reply, item, version);
      if (state.rule != null) return state;
      first ??= state;
    }
    return first;
  }

  Future<void> applyLearning({
    required String decision,
    required ReceiptLearningState state,
    String? category,
    String? node,
  }) async {
    final undo = category == null;
    if (!ledgerUuid.hasMatch(decision) ||
        (node != null &&
            (undo || state.version != 2 || !ledgerUuid.hasMatch(node))) ||
        (undo ? state.rule == null : !categories.containsKey(category))) {
      throw ArgumentError('Invalid receipt category decision');
    }
    final action = undo ? 'undo' : 'remember';
    final reply = await _post(
      '/v${state.version}/receipt-item-decisions/$decision',
      utf8.encode(
        jsonEncode({
          'action': action,
          'approved': true,
          'item': state.item,
          'expected_revision': state.revision,
          if (undo) 'undo_decision_id': state.rule else 'category_id': category,
          if (!undo) 'learn': true,
          if (!undo && state.version == 2 && node != null)
            'category_node_id': node,
        }),
      ),
      method: 'PUT',
      onError: (status) => switch (status) {
        409 =>
          'The saved category changed. Review the current rule before trying again.',
        404 =>
          'The desktop could not find this category or support this decision.',
        400 => 'The desktop could not use this item to remember a category.',
        _ => 'Could not confirm the category change on the desktop.',
      },
    );
    if (reply is! Map ||
        reply['decision_id'] != decision ||
        reply['action'] != action ||
        reply['revision'] != decision) {
      throw const FormatException('Invalid receipt category decision response');
    }
    final result = _learningState(reply, state.item, state.version);
    if (!undo &&
        (result.rule != decision ||
            result.category != category ||
            result.node != node)) {
      throw const FormatException('Invalid remembered category');
    }
  }

  Future<(Object?, int)> _categoryLookup(
    String route,
    Map<String, Object?> body,
    String error,
  ) async {
    final bytes = utf8.encode(jsonEncode(body));
    if (categoryAware && !_legacyRoutes.contains(route)) {
      final reply = await _post(
        '/v2/$route',
        bytes,
        optional: true,
        onError: (_) => error,
      );
      if (reply != null) return (reply, 2);
      _legacyRoutes.add(route);
    }
    return (
      await _post('/v1/$route', bytes, optional: true, onError: (_) => error),
      1,
    );
  }

  String? _suggestionNode(Map suggestion, int version) {
    if (version == 1) return null;
    final node = suggestion['category_node_id'];
    if (!suggestion.containsKey('category_node_id') ||
        (node != null && (node is! String || !ledgerUuid.hasMatch(node)))) {
      throw const FormatException('Invalid custom category');
    }
    return node as String?;
  }

  ReceiptLearningState _learningState(
    Object? reply,
    Map<String, String> item,
    int version,
  ) {
    const invalid = FormatException(
      'Invalid receipt category learning response',
    );
    if (reply is! Map ||
        !reply.containsKey('revision') ||
        !reply.containsKey('suggestion')) {
      throw invalid;
    }
    final revision = reply['revision'];
    if (revision != null &&
        (revision is! String || !ledgerUuid.hasMatch(revision))) {
      throw invalid;
    }
    final suggestion = reply['suggestion'];
    if (suggestion == null) {
      return (
        item: item,
        revision: revision as String?,
        rule: null,
        category: null,
        node: null,
        version: version,
      );
    }
    if (revision is! String ||
        suggestion is! Map ||
        !categories.containsKey(suggestion['category_id']) ||
        suggestion['rule_version'] is! String ||
        !ledgerUuid.hasMatch(suggestion['rule_version'] as String)) {
      throw invalid;
    }
    return (
      item: item,
      revision: revision,
      rule: suggestion['rule_version'] as String,
      category: suggestion['category_id'] as String,
      node: _suggestionNode(suggestion, version),
      version: version,
    );
  }

  Future<Object?> _post(
    String path,
    List<int> bytes, {
    bool optional = false,
    String method = 'POST',
    required String Function(int) onError,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    Future<Object?> exchange() async {
      final request = await client.openUrl(method, endpoint.resolve(path));
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      request.headers.contentType = ContentType.json;
      request.contentLength = bytes.length;
      request.add(bytes);
      final response = await request.close();
      if (optional && response.statusCode == 404) return null;
      if (optional && response.statusCode == 400) {
        return _rejectedCategoryIdentity;
      }
      if (response.statusCode != 200 &&
          !(method == 'PUT' && response.statusCode == 201)) {
        throw ReceiptAnalysisException(
          onError(response.statusCode),
          status: response.statusCode,
        );
      }
      final data = <int>[];
      await for (final chunk in response) {
        if (data.length + chunk.length > 1024 * 1024) {
          throw const FormatException('Receipt draft is too large');
        }
        data.addAll(chunk);
      }
      final decoded = jsonDecode(utf8.decode(data));
      if (decoded == null) {
        throw const FormatException('Missing desktop response');
      }
      return decoded;
    }

    try {
      return await exchange().timeout(const Duration(seconds: 20));
    } finally {
      client.close(force: true);
    }
  }

  ReceiptAnalysisDraft _readDraft(
    Object? reply,
    String session,
    String source,
    List<ReceiptAnalysisSegment> segments,
  ) {
    const invalid = FormatException('Invalid desktop receipt draft');
    if (reply is! Map ||
        reply['schema_version'] != 1 ||
        reply['session_id'] != session ||
        reply['source'] != source ||
        reply['draft'] is! Map ||
        reply['issues'] is! List) {
      throw invalid;
    }
    final draft = reply['draft'] as Map;
    final currency = draft['currency'];
    final total = draft['total_minor'];
    final rows = draft['items'];
    final reconciliation = draft['reconciliation'];
    final remainder = reconciliation is Map
        ? reconciliation['total_remainder_minor']
        : null;
    if ((currency != null && !const {'EUR', 'USD', 'EGP'}.contains(currency)) ||
        (total != null && (total is! int || total < 0)) ||
        rows is! List) {
      throw invalid;
    }
    final items = <ReceiptAnalysisItem>[];
    for (final row in rows) {
      if (row is! Map) throw invalid;
      final label = row['description'];
      final amount = row['amount_minor'];
      final category = row['category'];
      final subcategory = row['subcategory'];
      final barcode = row['barcode'];
      if ((label != null && label is! String) ||
          (amount != null && (amount is! int || amount < 0)) ||
          (category != null && category is! String) ||
          (subcategory != null && subcategory is! String)) {
        throw invalid;
      }
      items.add((
        description: label as String? ?? '',
        barcode:
            barcode is String &&
                RegExp(r'^(?:[0-9]{8}|[0-9]{12,14})$').hasMatch(barcode) &&
                _validBarcode(barcode)
            ? barcode
            : null,
        amount: amount as int?,
        category: category as String?,
        subcategory: subcategory as String?,
      ));
    }
    final issues = <String>[];
    for (final issue in reply['issues'] as List) {
      if (issue is! Map || issue['code'] is! String) throw invalid;
      issues.add(issue['code'] as String);
    }
    final views = <ReceiptViewSuggestion>[];
    final suggestions = reply['view_suggestions'] ?? const [];
    if (suggestions is! List) throw invalid;
    final seen = <int>{};
    for (final hint in suggestions) {
      if (hint is! Map) throw invalid;
      final ordinal = hint['ordinal'];
      final view = hint['suggested_view'];
      if (ordinal is! int ||
          ordinal < 1 ||
          ordinal > segments.length ||
          hint['segment_id'] != segments[ordinal - 1].id ||
          segments[ordinal - 1].view != 'auto' ||
          !seen.add(ordinal) ||
          (view != null && view != 'wide' && view != 'close')) {
        throw invalid;
      }
      views.add((photo: ordinal, view: view as String?));
    }
    final corrections = <List<({String action, int amount})>>[];
    final proposals = reply['suggestions'] ?? const [];
    if (proposals is! List || proposals.length > 12) throw invalid;
    for (final proposal in proposals) {
      if (proposal is! Map ||
          currency == null ||
          proposal['currency'] != currency ||
          proposal['changes'] is! List) {
        throw invalid;
      }
      final changes = proposal['changes'] as List;
      if (changes.isEmpty || changes.length > 3) throw invalid;
      final correction = <({String action, int amount})>[];
      for (final change in changes) {
        if (change is! Map) throw invalid;
        final action = change['action'];
        final amount = change['amount_minor'];
        if ((action != 'add' && action != 'remove') ||
            amount is! int ||
            amount < 0) {
          throw invalid;
        }
        correction.add((action: action as String, amount: amount));
      }
      corrections.add(correction);
    }
    return (
      currency: currency as String?,
      total: total as int?,
      remainder: remainder is int ? remainder : null,
      items: items,
      issues: issues,
      views: views,
      corrections: corrections,
    );
  }
}
