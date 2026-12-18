import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker/receipt_view.dart';
import 'package:talker/valu_plan_draft.dart';

const _text = '''
Plan: Synthetic laptop
Plan ID: TEST-123
Installment 1 | Due 2027-01-20 | EGP 120.00
Installment 1 | Due 2027-01-20 | EGP 120.00
Installment 2 | Due 2027-02-30 |
''';

void main() {
  test('only matching explicit identities suppress a replayed row', () {
    final draft = ValuPlanDraft.fromText('''
$_text
Installment 1 | Due 2027-01-22 | EGP 120.00
Installment 3 Due date: 2027-01-20 120.00 USD
Installment | Due 2027-01-20 | EGP 120.00
Installment | Due 2027-01-20 | EGP 120.00
''');
    expect(draft.label, 'Synthetic laptop');
    expect(draft.rows.map((row) => row.number), ['1', '2', '1', '3', '', '']);
    expect(draft.rows.where((row) => row.conflict).map((row) => row.number), [
      '1',
      '1',
    ]);
    expect(isValuDueDate(draft.rows[1].date), isFalse);
    expect(draft.rows[3].amount, '120.00');
    expect(draft.rows[3].currency, 'USD');
    expect(draft.rows[1].amount, isEmpty);
    expect(draft.rows[1].currency, isEmpty);
    expect(
      ValuPlanDraft.fromText(_text.replaceFirst('Plan ID: TEST-123', '')).rows,
      hasLength(3),
    );
  });

  testWidgets('a shared image opens and reopens one private editable draft', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final drafts = <String, String>{};
    final writes = <String>[];
    messenger.setMockMethodCallHandler(receiptChannel, (call) async {
      switch (call.method) {
        case 'list':
          return [
            {
              'id': 'synthetic-valu-image',
              'path': 'synthetic-valu-image.png',
              'receivedAt': 1796028832000,
              'bytes': 100,
              'captureKind': 'manual_share',
            },
          ];
        case 'pendingPhoto':
          return false;
        case 'captureSessionStatus':
          return null;
        case 'readReceiptText':
          expect(call.arguments['id'], 'synthetic-valu-image');
          return _text;
        case 'readValuPlanDraft':
          return drafts[call.arguments['id']];
        case 'saveValuPlanDraft':
          final id = call.arguments['id'] as String;
          writes.add(id);
          drafts[id] = call.arguments['draft'] as String;
          return null;
        default:
          throw StateError('Unexpected channel call: ${call.method}');
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(receiptChannel, null));
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: ReceiptInboxView())),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Shared image'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Read text'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Draft installment schedule'));
    await tester.pumpAndSettle();
    expect(writes, isEmpty);
    expect(find.text('Synthetic laptop'), findsOneWidget);
    expect(find.text('Installment 1'), findsOneWidget);
    final label = find.widgetWithText(TextFormField, 'Plan label');
    await tester.enterText(label, 'Edited synthetic plan');
    final due = find.widgetWithText(TextFormField, 'Due date').first;
    await tester.ensureVisible(due);
    await tester.enterText(due, '2027-01-21');
    await tester.tap(find.text('Save private draft'));
    await tester.pumpAndSettle();

    expect(writes, ['synthetic-valu-image']);
    final draft = ValuPlanDraft.decode(drafts.values.single);
    expect(draft.label, 'Edited synthetic plan');
    expect(draft.rows.map((row) => row.date), ['2027-01-21', '2027-02-30']);
    expect(draft.rows.first.currency, 'EGP');
    expect(draft.rows.first.amount, '120.00');
    expect(draft.rows.last.currency, isEmpty);

    await tester.tap(find.text('Draft installment schedule'));
    await tester.pumpAndSettle();
    expect(find.text('Edited synthetic plan'), findsOneWidget);
    expect(find.text('2027-01-21'), findsOneWidget);
    expect(writes, hasLength(1));
  });
}
