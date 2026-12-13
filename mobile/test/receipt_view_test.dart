import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker/receipt_view.dart';

void main() {
  testWidgets('screenshot sessions require explicit start and selection', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final actions = <String>[];
    bool? active;
    messenger.setMockMethodCallHandler(receiptChannel, (call) async {
      switch (call.method) {
        case 'list':
          return [];
        case 'pendingPhoto':
          return false;
        case 'captureSessionStatus':
          return active == null ? null : {'active': active, 'screenshot': true};
        case 'startScreenshotSession':
        case 'addSessionScreenshot':
        case 'stopCaptureSession':
          actions.add(call.method);
          active = call.method != 'stopCaptureSession';
          return null;
      }
      throw StateError('Unexpected receipt method ${call.method}');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(receiptChannel, null));
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: ReceiptInboxView())),
    );
    await tester.pumpAndSettle();
    expect(actions, isEmpty);

    await tester.tap(find.text('Start screenshot session'));
    await tester.pumpAndSettle();
    expect(actions, ['startScreenshotSession']);
    expect(find.text('Screenshot session active'), findsOneWidget);

    await tester.tap(find.text('Add screenshot'));
    await tester.pumpAndSettle();
    expect(actions, ['startScreenshotSession', 'addSessionScreenshot']);

    await tester.tap(find.text('Screenshot session active'));
    await tester.pumpAndSettle();
    expect(actions.last, 'stopCaptureSession');
    expect(find.text('Screenshot session off'), findsOneWidget);
    expect(find.text('Add screenshot'), findsNothing);
  });

  testWidgets('receipt text is requested by local evidence ID', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final reads = <(String, String)>[];
    messenger.setMockMethodCallHandler(receiptChannel, (call) async {
      switch (call.method) {
        case 'pendingPhoto':
          return false;
        case 'captureSessionStatus':
          return null;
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
      if (call.method == 'captureSessionStatus') return null;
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
        (call) async => switch (call.method) {
          'pendingPhoto' => true,
          'captureSessionStatus' => null,
          _ => [
            {
              'id': 'synthetic-review',
              'path': null,
              'receivedAt': 1796028832000,
              'bytes': 16384,
            },
          ],
        },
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

  testWidgets('groups and orders camera photos and stops incoming capture', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    var active = true;
    var showOff = false;
    final stops = <bool>[];
    Map<String, Object?> photo(int number) => {
      'id': 'synthetic-$number',
      'path': null,
      'receivedAt': 1796028832000 + number,
      'bytes': 100,
      'captureKind': 'camera_photo',
      'sessionId': 'synthetic-session',
      'segmentNumber': number,
    };
    messenger.setMockMethodCallHandler(receiptChannel, (call) async {
      switch (call.method) {
        case 'list':
          return [photo(2), photo(1)];
        case 'pendingPhoto':
          return false;
        case 'captureSessionStatus':
          return active || showOff
              ? {'active': active, 'remainingMs': null}
              : null;
        case 'stopCaptureSession':
          showOff = call.arguments['showOff'] as bool;
          stops.add(showOff);
          active = false;
          return null;
        default:
          throw StateError(call.method);
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(receiptChannel, null));
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: ReceiptInboxView())),
    );
    await tester.pumpAndSettle();
    expect(find.text('Receipt session · 2 photos'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Receipt photo 1')).dy,
      lessThan(tester.getTopLeft(find.text('Receipt photo 2')).dy),
    );
    expect(find.text('Take next receipt photo'), findsOneWidget);
    await tester.tap(find.text('Talker active'));
    await tester.pumpAndSettle();
    expect(stops, [true]);
    expect(find.text('Talker off'), findsOneWidget);
    expect(find.text('Take receipt photo'), findsOneWidget);
    await tester.drag(find.text('Talker off'), const Offset(500, 0));
    await tester.pumpAndSettle();
    expect(stops, [true, false]);
    expect(find.text('Talker off'), findsNothing);
  });

  testWidgets('edits a view and excludes, restores and splits saved photos', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final actions = <String>[];
    String? role;
    var excluded = false;
    var split = false;
    Map<String, Object?> photo(int position) => {
      'id': 'synthetic-$position',
      'path': null,
      'receivedAt': 1796028832000 + position,
      'bytes': 100,
      'captureKind': 'camera_photo',
      'sessionId': position == 2 && split ? 'second-session' : 'first-session',
      'segmentNumber': position,
      'receiptView': position == 2 ? role : null,
      'receiptExcluded': position == 2 && excluded,
    };
    messenger.setMockMethodCallHandler(receiptChannel, (call) async {
      switch (call.method) {
        case 'list':
          return [photo(2), photo(1)];
        case 'pendingPhoto':
          return false;
        case 'captureSessionStatus':
          return null;
        case 'editReceiptSessionPhoto':
          expect(call.arguments['id'], 'synthetic-2');
          final action = call.arguments['action'] as String;
          actions.add(action);
          switch (action) {
            case 'close':
              role = 'close';
            case 'exclude':
              excluded = true;
            case 'include':
              excluded = false;
            case 'split':
              split = true;
          }
          return null;
        default:
          throw StateError(call.method);
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(receiptChannel, null));
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: ReceiptInboxView())),
    );
    await tester.pumpAndSettle();

    Future<void> edit(String entry) async {
      final menu = find.byTooltip('Edit Receipt photo 2');
      await tester.ensureVisible(menu);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text(entry));
      await tester.pumpAndSettle();
    }

    await edit('Label as close-up');
    expect(find.textContaining('· Close-up'), findsOneWidget);
    await edit('Exclude from this receipt');
    expect(
      find.textContaining('Excluded from receipt analysis'),
      findsOneWidget,
    );
    await edit('Include again');
    expect(find.textContaining('Excluded from receipt analysis'), findsNothing);
    await edit('Start another receipt here');
    expect(find.text('Receipt session · 1 photo'), findsNWidgets(2));
    expect(actions, ['close', 'exclude', 'include', 'split']);
  });
}
