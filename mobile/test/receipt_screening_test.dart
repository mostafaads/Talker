import 'package:flutter_test/flutter_test.dart';
import 'package:talker/receipt_screening.dart';

void main() {
  test('finds more than one receipt cue in English and Arabic OCR', () {
    expect(
      looksLikeReceipt(
        'RECEIPT\nTissues 35.00\nChocolate 20.00\nGrand total EGP 55.00',
      ),
      isTrue,
    );
    expect(
      looksLikeReceipt(
        'فاتورة ضريبية\nمناديل ٣٥٫٠٠\nشوكولاتة ٢٠٫٠٠\nالإجمالي ٥٥٫٠٠ جنيه',
      ),
      isTrue,
    );
    expect(
      looksLikeReceipt(
        'Sample corner shop\nItem A 3.50\nItem B 7.50\nTotal EGP 11.00\nCash',
      ),
      isTrue,
    );
  });

  test('ordinary and ambiguous text stays in manual review', () {
    for (final text in [
      '',
      'My account\nTotal EGP 55.00',
      'Shopping cart\nTissues 35.00\nChocolate 20.00\nGrand total EGP 55.00\nCard',
      'My chat\nYou said the total was 55.00 EGP',
      'Receipt\nSet up and install the new app',
      'Tax invoice\nGrand total',
    ]) {
      expect(looksLikeReceipt(text), isFalse, reason: text);
    }
  });
}
