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
  String? label,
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
  const ReceiptAnalysisException(this.message);
  final String message;
}

class ReceiptAnalysisApi {
  ReceiptAnalysisApi(this.endpoint, this.token, {bool debug = false}) {
    if (desktopEndpoint(endpoint.toString(), debug: debug) == null ||
        !RegExp(r'^[!-~]{32,}$').hasMatch(token)) {
      throw const ReceiptAnalysisException(
        'Set your desktop URL and sync token in Sync.',
      );
    }
  }

  final Uri endpoint;
  final String token;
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
    final reply = await _post(
      '/v1/receipt-item-category-suggestions',
      utf8.encode(
        jsonEncode({
          'item': {
            if (identity.barcode case final barcode?) 'barcode': barcode,
            if (identity.product case final product?) 'product': product,
            if (identity.merchant case final merchant?) 'merchant': merchant,
          },
          if (currency != null) 'currency': currency,
        }),
      ),
      optional: true,
      onError: (_) => 'Category suggestions are temporarily unavailable.',
    );
    if (reply == null) return null;
    if (identical(reply, _rejectedCategoryIdentity)) {
      return (status: 'product_unidentified', category: null, label: null);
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
          label: label as String?,
        );
      default:
        throw invalid;
    }
  }

  Future<Object?> _post(
    String path,
    List<int> bytes, {
    bool optional = false,
    required String Function(int) onError,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    Future<Object?> exchange() async {
      final request = await client.postUrl(endpoint.resolve(path));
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
      if (response.statusCode != 200) {
        throw ReceiptAnalysisException(onError(response.statusCode));
      }
      final data = <int>[];
      await for (final chunk in response) {
        if (data.length + chunk.length > 1024 * 1024) {
          throw const FormatException('Receipt draft is too large');
        }
        data.addAll(chunk);
      }
      return jsonDecode(utf8.decode(data));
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
