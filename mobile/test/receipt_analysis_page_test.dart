import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker/receipt_analysis_page.dart';

void main() {
  testWidgets(
    'previews redacted OCR and requires review after another redaction',
    (tester) async {
      const channel = MethodChannel('test.receipt-analysis-review');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'readReceiptText');
        return 'Chocolate 5.00 EUR\nCard number: 4111 1111 1111 1111\nTotal 5.00 EUR';
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        MaterialApp(
          home: ReceiptAnalysisPage(
            channel: channel,
            session: '58697106-6ff7-4f91-8414-bcf7ab6f1802',
            source: 'camera_photo',
            photos: const [
              (id: 'e36679b0-7f56-4c61-96b3-b9c76aecd520', view: 'auto'),
            ],
            endpoint: Uri.parse('http://127.0.0.1:8765'),
            token: 'synthetic-receipt-test-token-aaaaaaaa',
          ),
        ),
      );
      await tester.pumpAndSettle();
      final field = find.byType(TextField);
      expect(
        tester.widget<TextField>(field).controller!.text,
        'Chocolate 5.00 EUR\nTotal 5.00 EUR',
      );
      await tester.enterText(field, 'Chocolate 10.00 EUR\nPhone: 01234567890');
      final approve = find.text('Approve and send text');
      await tester.ensureVisible(approve);
      await tester.tap(approve);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(field).controller!.text,
        'Chocolate 10.00 EUR',
      );
      expect(
        find.textContaining('Check this version before sending'),
        findsOneWidget,
      );
      await tester.tap(approve);
      await tester.pumpAndSettle();
      expect(
        find.text('The desktop could not accept this receipt selection.'),
        findsOneWidget,
      );
    },
  );
}
