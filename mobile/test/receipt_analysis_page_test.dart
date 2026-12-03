import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker/receipt_analysis_page.dart';

void main() {
  testWidgets(
    'requires redaction review and restores approved text after reopening',
    (tester) async {
      const channel = MethodChannel('test.receipt-analysis-review');
      final messenger = tester.binding.defaultBinaryMessenger;
      String? saved;
      var reads = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'readAnalysisRetry':
            expect(call.arguments['origin'], 'http://127.0.0.1:8765');
            return saved;
          case 'writeAnalysisRetry':
            expect(call.arguments['clear'], false);
            saved = call.arguments['payload'] as String;
            expect(saved, isNot(contains('01234567890')));
            return null;
          case 'readReceiptText':
            reads++;
            return 'Chocolate 5.00 EUR\nCard number: 4111 1111 1111 1111\nTotal 5.00 EUR';
          default:
            fail('Unexpected receipt method ${call.method}');
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      Future<void> openReview() => tester.pumpWidget(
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
      await openReview();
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
      expect(saved, isNull);
      await tester.tap(approve);
      await tester.pumpAndSettle();
      expect(
        find.text('The desktop could not accept this receipt selection.'),
        findsOneWidget,
      );
      final approved = saved;
      expect(approved, contains('Chocolate 10.00 EUR'));
      await tester.pumpWidget(const SizedBox.shrink());
      await openReview();
      await tester.pumpAndSettle();
      expect(reads, 1);
      expect(
        tester.widget<TextField>(field).controller!.text,
        'Chocolate 10.00 EUR',
      );
      expect(find.textContaining('ready to review and resend'), findsOneWidget);
      expect(saved, approved);
    },
  );
}
