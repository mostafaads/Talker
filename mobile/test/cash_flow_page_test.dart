import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker/cash_flow.dart';
import 'package:talker/cash_flow_page.dart';
import 'package:talker/ledger.dart';
import 'package:talker/sync.dart';

import 'desktop_sync_test.dart' show TestOutbox;

void main() {
  testWidgets('the open statement reloads after a confirmed feed page', (
    tester,
  ) async {
    const origin = 'https://talker.test';
    const sourceId = '11111111-1111-4111-8111-111111111111';
    final revision = ValueNotifier(0);
    addTearDown(revision.dispose);
    final store = AndroidCashFlow(onStatementChanged: () => revision.value++);
    var cached = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(AndroidOutbox.channel, (call) async {
      expectSync(call.arguments['endpoint'], origin);
      switch (call.method) {
        case 'cashFlowStatement':
          return {'complete': true, 'records': cached};
        case 'incomeSources':
          return [
            {'source_id': sourceId, 'label': 'Synthetic source'},
          ];
        case 'pendingIncome':
          return [];
        case 'applyCashFlowPage':
          final records =
              jsonDecode(call.arguments['records'] as String) as List;
          cached = records.map(jsonEncode).toList();
          return null;
        default:
          throw StateError('Unexpected ${call.method}');
      }
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(AndroidOutbox.channel, null),
    );

    final day = DateTime.utc(2026, 11, 30);
    var manualRefreshes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: CashFlowPage(
          store: store,
          statementRevision: revision,
          outbox: TestOutbox(),
          endpoint: Uri.parse(origin),
          period: SpendingPeriod.custom,
          range: SpendingRange(day, day),
          refreshSync: () async {
            manualRefreshes++;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('No cash flow in this period.'), findsOneWidget);

    final income = CashFlowRecord.fromMap({
      'event_id': '22222222-2222-4222-8222-222222222222',
      'transaction_id': '33333333-3333-4333-8333-333333333333',
      'kind': 'income',
      'source': 'manual_income',
      'income_source_id': sourceId,
      'label': 'Synthetic new payment',
      'occurred_at': '2026-11-30T08:00:00Z',
      'time_zone': 'Africa/Cairo',
      'amount_minor': 4200,
      'currency': 'EGP',
      'status': 'confirmed',
    });
    await store.applyPage(
      origin,
      'first',
      [income],
      replace: false,
      complete: false,
    );
    await tester.pumpAndSettle();
    expect(revision.value, 0);
    expect(find.text('Money in'), findsNothing);

    await store.applyPage(
      origin,
      'last',
      [income],
      replace: false,
      complete: true,
    );
    await tester.pumpAndSettle();
    expect(revision.value, 1);
    expect(find.text('Money in'), findsOneWidget);
    expect(find.text('EGP 42.00'), findsWidgets);
    expect(manualRefreshes, 0);
  });
}
