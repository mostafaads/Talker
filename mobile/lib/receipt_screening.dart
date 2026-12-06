final _receiptHeading = RegExp(
  r'(?:^|\s|[:#])(?:receipt|tax invoice|فاتور[هة]|ايصال)(?=$|\s|[:#])',
);
final _totalLabel = RegExp(
  r'^(?:grand total|total paid|total due|total|amount paid|'
  r'المجموع الكلي|الاجمالي|المجموع|اجمالي|المبلغ المدفوع)(?=$|\s|:)',
);
final _money = RegExp(r'\d+(?:[.,]\d{2})(?!\d)');
final _amount = RegExp(r'(?:^|[\s:])\d+(?:[.,]\d{1,2})?(?=$|\s)');
final _currency = RegExp(
  r'(?:\b(?:egp|usd|sar|aed|eur|gbp)\b|ج\s*\.?\s*م|جنيه)',
);
final _payment = RegExp(
  r'^(?:payment method|paid by|paid in|cash|card|طريق[هة] الدفع|الدفع|نقدا?|بطاق[هة])(?=$|\s|:)',
);
final _unpaid = RegExp(
  r'^(?:shopping cart|your cart|checkout|order summary|سلة التسوق|ملخص الطلب)(?=$|\s|:)',
);
final _summaryLine = RegExp(
  r'^(?:subtotal|discount|vat|tax|change|اجمالي فرعي|خصم|ضريب[هة]|الباقي)(?=$|\s|:)',
);

bool looksLikeReceipt(String text) {
  final lines = text
      .toLowerCase()
      .replaceAllMapped(RegExp(r'[٠-٩۰-۹]'), (match) {
        final code = match[0]!.codeUnitAt(0);
        return (code - (code >= 0x06f0 ? 0x06f0 : 0x0660)).toString();
      })
      .replaceAll(RegExp(r'[أإآ]'), 'ا')
      .replaceAll(RegExp(r'[\u064B-\u065F\u0640]'), '')
      .replaceAll('٫', '.')
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .toList();
  final hasHeading = lines.any(_receiptHeading.hasMatch);
  if (!hasHeading && lines.any(_unpaid.hasMatch)) return false;
  final totalLines = lines.where(_totalLabel.hasMatch);
  final hasTotal = totalLines.any((line) => _amount.hasMatch(line));
  if (!hasTotal) return false;
  final hasCurrency = lines.any(_currency.hasMatch);
  final pricedRows = lines
      .where(
        (line) =>
            !_totalLabel.hasMatch(line) &&
            !_summaryLine.hasMatch(line) &&
            !_payment.hasMatch(line) &&
            _money.hasMatch(line),
      )
      .length;
  return (hasHeading && (hasCurrency || pricedRows > 0)) ||
      (pricedRows > 1 && hasCurrency && lines.any(_payment.hasMatch));
}
