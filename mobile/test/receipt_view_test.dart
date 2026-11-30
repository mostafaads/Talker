import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker/receipt_view.dart';

void main() {
  testWidgets('review opens with instructions when no receipt was shared', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(receiptChannel, (call) async => []);
    addTearDown(() => messenger.setMockMethodCallHandler(receiptChannel, null));
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: ReceiptInboxView())),
    );
    await tester.pumpAndSettle();
    expect(find.text('Receipt review'), findsOneWidget);
    expect(find.textContaining('tap Share'), findsOneWidget);
  });

  testWidgets(
    'a missing original staged image keeps its review record visible',
    (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        receiptChannel,
        (call) async => [
          {
            'id': 'synthetic-review',
            'path': null,
            'receivedAt': 1796028832000,
            'bytes': 16384,
          },
        ],
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(receiptChannel, null),
      );
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: ReceiptInboxView())),
      );
      await tester.pumpAndSettle();
      expect(find.text('1 image awaiting review'), findsOneWidget);
      expect(find.textContaining('Image unavailable'), findsOneWidget);
    },
  );
}
