import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker/bank_alert_review_page.dart';
import 'package:talker/sync.dart';

void main() {
  testWidgets(
    'bank refunds request the selected desktop ledger while offline',
    (tester) async {
      const origin = 'https://talker.test';
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(AndroidOutbox.channel, (call) async {
        switch (call.method) {
          case 'bankList':
            expect(call.arguments, {'origin': origin});
            return [
              jsonEncode({
                'id': '11111111-1111-4111-8111-111111111111',
                'status': 'pending',
                'candidate': {
                  'kind': 'refund',
                  'provider': 'valu',
                  'merchant': 'Synthetic refund',
                  'currency': 'EGP',
                  'amount_minor': 5000,
                },
              }),
            ];
          case 'ledger':
            expect(call.arguments, {'endpoint': origin});
            return [
              {
                'event_id': '22222222-2222-4222-8222-222222222222',
                'transaction_id': '33333333-3333-4333-8333-333333333333',
                'occurred_at': '2026-10-22T08:00:00Z',
                'time_zone': 'Africa/Cairo',
                'merchant': 'Connected desktop expense',
                'amount_minor': 29700,
                'currency': 'EGP',
                'category_id': 'dining',
                'source': 'manual',
                'status': 'confirmed',
              },
            ];
        }
        throw StateError('Unexpected bank method ${call.method}');
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(AndroidOutbox.channel, null),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: BankAlertReviewPage(endpoint: Uri.parse(origin), token: ''),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Synthetic refund'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Connected desktop expense'), findsOneWidget);
    },
  );

  testWidgets('only approved NBE sources offer synthetic transfer alerts', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(AndroidOutbox.channel, (call) async {
      if (call.method == 'ledger') return [];
      if (call.method != 'bankList') {
        throw StateError('Unexpected ${call.method}');
      }
      return [
        jsonEncode({
          'id': 'synthetic-nbe',
          'provider': 'nbe',
          'status': 'active',
        }),
        jsonEncode({
          'id': 'synthetic-valu',
          'provider': 'valu',
          'status': 'active',
        }),
        jsonEncode({
          'id': 'unsupported-test-transfer',
          'status': 'pending',
          'candidate': {
            'kind': 'transfer_leg',
            'provider': 'valu',
            'merchant': 'Synthetic unsupported transfer',
            'currency': 'EGP',
            'amount_minor': 3000,
          },
        }),
      ];
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(AndroidOutbox.channel, null),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: BankAlertReviewPage(
          endpoint: Uri.parse('https://talker.test'),
          token: '',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Synthetic unsupported transfer'));
    await tester.pumpAndSettle();
    expect(
      find.text('Synthetic transfers require an approved NBE source.'),
      findsOneWidget,
    );
    expect(find.text('Submit and check matches'), findsNothing);
    await tester.tap(find.text('All bank alerts'));
    await tester.pumpAndSettle();
    final valu = find.text('valU');
    await tester.ensureVisible(valu);
    await tester.tap(valu);
    await tester.pumpAndSettle();
    expect(find.text('Add incoming transfer'), findsNothing);
    expect(find.text('Add outgoing transfer'), findsNothing);
    final nbe = find.text('NBE');
    await tester.ensureVisible(nbe);
    await tester.tap(nbe);
    await tester.pumpAndSettle();
    final scrollable = find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first;
    final incoming = find.text('Add incoming transfer');
    await tester.scrollUntilVisible(incoming, 140, scrollable: scrollable);
    expect(incoming, findsOneWidget);
  });
}
