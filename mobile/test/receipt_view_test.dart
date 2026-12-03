import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker/receipt_view.dart';

void main() {
  testWidgets('receipt text is requested by local evidence ID', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final reads = <(String, String)>[];
    messenger.setMockMethodCallHandler(receiptChannel, (call) async {
      switch (call.method) {
        case 'pendingPhoto':
          return false;
        case 'list':
          return [
            {
              'id': 'synthetic-receipt',
              'path': 'synthetic-receipt-fixture.png',
              'receivedAt': 1796028832000,
              'bytes': 16384,
              'captureKind': 'camera_photo',
            },
          ];
        case 'readReceiptText':
          reads.add((
            call.arguments['id'] as String,
            call.arguments['language'] as String,
          ));
          return call.arguments['language'] == 'arabic'
              ? 'فاتورة\nمناديل ١٨٫٢٥\nالإجمالي ١٨٫٢٥ جنيه'
              : 'Synthetic total EGP 18.25';
      }
      throw StateError('Unexpected receipt method ${call.method}');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(receiptChannel, null));
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: ReceiptInboxView())),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Camera photo'));
    await tester.pumpAndSettle();
    expect(reads, isEmpty);
    await tester.tap(find.text('Read text'));
    await tester.pumpAndSettle();
    expect(reads, [('synthetic-receipt', 'mixed')]);
    expect(find.text('Needs receipt review'), findsOneWidget);
    final text = tester.widget<SelectableText>(find.byType(SelectableText));
    expect(text.data, 'Synthetic total EGP 18.25');
    await tester.tap(find.text('English + Arabic'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Arabic only').last);
    await tester.pumpAndSettle();
    expect(reads.last, ('synthetic-receipt', 'arabic'));
    expect(find.text('Likely a receipt'), findsOneWidget);
  });

  testWidgets('review opens with instructions when no receipt was shared', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final cameraActions = <String>[];
    final chosenKinds = <String>[];
    messenger.setMockMethodCallHandler(receiptChannel, (call) async {
      if (call.method == 'list') return [];
      if (call.method == 'pendingPhoto') return false;
      if (call.method == 'pickReceiptImage') {
        chosenKinds.add(call.arguments['captureKind'] as String);
      } else {
        cameraActions.add(call.method);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(receiptChannel, null));
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: ReceiptInboxView())),
    );
    await tester.pumpAndSettle();
    expect(find.text('Receipt review'), findsOneWidget);
    expect(find.textContaining('tap Share'), findsOneWidget);
    await tester.tap(find.text('Take receipt photo'));
    await tester.pumpAndSettle();
    expect(cameraActions, ['takePhoto']);
    await tester.tap(find.text('Choose existing image'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Screenshot'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose existing image'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Receipt photo'));
    await tester.pumpAndSettle();
    expect(chosenKinds, ['screenshot', 'camera_photo']);
  });

  testWidgets(
    'a missing original staged image keeps its review record visible',
    (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        receiptChannel,
        (call) async => call.method == 'pendingPhoto'
            ? true
            : [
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
      expect(find.text('Retry saved photo'), findsOneWidget);
    },
  );
}
