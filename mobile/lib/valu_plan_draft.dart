import 'dart:convert';

import 'sync.dart' show parseDecimalAmount;

typedef ValuPlanRow = ({
  String number,
  String date,
  String amount,
  String currency,
  bool conflict,
});

class ValuPlanDraft {
  const ValuPlanDraft(this.label, this.rows);

  final String label;
  final List<ValuPlanRow> rows;

  /// Reads only explicit installment lines. OCR layouts that do not match stay
  /// editable as an empty draft alongside the original text.
  factory ValuPlanDraft.fromText(String text) {
    final lines = const LineSplitter().convert(text);
    final label = _heading(lines, 'Plan');
    final planIds = _headings(lines, 'Plan ID').toSet();
    final hasPlanId =
        planIds.length == 1 &&
        RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]{2,40}$').hasMatch(planIds.single);
    final rows = <ValuPlanRow>[];
    final byNumber = <String, Set<ValuPlanRow>>{};
    for (final line in lines) {
      final row = _readRow(line);
      if (row == null) continue;
      // Unnumbered rows and rows with uncertain plan identity stay separate.
      if (hasPlanId && row.number.isNotEmpty) {
        if (!byNumber.putIfAbsent(row.number, () => {}).add(row)) continue;
      }
      rows.add(row);
    }
    return ValuPlanDraft(label, [
      for (final row in rows)
        (
          number: row.number,
          date: row.date,
          amount: row.amount,
          currency: row.currency,
          conflict: (byNumber[row.number]?.length ?? 0) > 1,
        ),
    ]);
  }

  factory ValuPlanDraft.decode(String payload) {
    final values = jsonDecode(payload) as Map<String, dynamic>;
    return ValuPlanDraft(values['label'] as String, [
      for (final row in values['rows'] as List)
        (
          number: row['number'] as String,
          date: row['date'] as String,
          amount: row['amount'] as String,
          currency: row['currency'] as String,
          conflict: row['conflict'] as bool,
        ),
    ]);
  }

  String encode() => jsonEncode({
    'label': label,
    'rows': [
      for (final row in rows)
        {
          'number': row.number,
          'date': row.date,
          'amount': row.amount,
          'currency': row.currency,
          'conflict': row.conflict,
        },
    ],
  });
}

Iterable<String> _headings(List<String> lines, String label) {
  final heading = RegExp('^$label\\s*:\\s*(.+)', caseSensitive: false);
  return lines
      .map((line) => heading.firstMatch(line.trim())?.group(1)?.trim())
      .whereType<String>();
}

String _heading(List<String> lines, String label) {
  final values = _headings(lines, label).toSet();
  return values.length == 1 ? values.single : '';
}

final _plainRow = RegExp(
  r'^(Installment(?:\s+#?[1-9][0-9]{0,3})?)\s+'
  r'Due(?:\s+date)?\s*:?\s*(\S+)(?:\s+(.+))?$',
  caseSensitive: false,
);

ValuPlanRow? _readRow(String line) {
  final columns = line.split('|').map((part) => part.trim()).toList();
  final plain = _plainRow.firstMatch(line.trim());
  final parts = columns.length == 1 && plain != null
      ? [plain.group(1)!, plain.group(2)!, plain.group(3) ?? '']
      : columns;
  final identity = RegExp(
    r'^Installment(?:\s+#?([1-9][0-9]{0,3}))?$',
    caseSensitive: false,
  ).firstMatch(parts.first);
  if (identity == null) return null;
  final date = parts.length > 1
      ? parts[1].replaceFirst(RegExp(r'^Due\s*:?\s*', caseSensitive: false), '')
      : '';
  final payment = parts.skip(2).join(' | ');
  final leadingCurrency = RegExp(
    r'^([A-Za-z]{3})(?:\s+|$)',
  ).firstMatch(payment);
  final trailingCurrency = RegExp(r'\s+([A-Za-z]{3})$').firstMatch(payment);
  final currency = leadingCurrency ?? trailingCurrency;
  final amount = currency == null
      ? payment
      : payment.replaceRange(currency.start, currency.end, '').trim();
  return (
    number: identity.group(1) ?? '',
    date: date,
    amount: amount,
    currency: currency?.group(1)?.toUpperCase() ?? '',
    conflict: false,
  );
}

bool isValuDueDate(String text) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(text)) return false;
  final date = DateTime.tryParse(text);
  return date != null &&
      date.year > 0 &&
      date.toIso8601String().startsWith(text);
}

bool isValuDraftAmount(String text) =>
    parseDecimalAmount(text, maxWholeDigits: 7, allowZero: true) != null;
