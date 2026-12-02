import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker/safety_net.dart';
import 'package:talker/sync.dart';

void main() {
  test('valuation precision supports zero and larger asset values', () {
    int? valuation(String input) =>
        parseDecimalAmount(input, maxWholeDigits: 12, allowZero: true);

    expect(valuation('0'), 0);
    expect(valuation('12000000.25'), 1200000025);
    expect(valuation('1000000000000'), isNull);
    expect(valuation('1.005'), isNull);
    expect(parseEgp('0'), isNull);
    expect(parseEgp('12000000.25'), isNull);
  });

  testWidgets('saving a new asset updates the overview immediately', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final assets = <Map<String, Object?>>[];
    messenger.setMockMethodCallHandler(AndroidOutbox.channel, (call) async {
      if (call.method == 'safetyNet') {
        return {'assets': assets, 'valuations': []};
      }
      expect(call.method, 'addAsset');
      assets.add({
        'asset_id': 'new-asset',
        'label': call.arguments['label'],
        'asset_type': call.arguments['assetType'],
        'availability': call.arguments['availability'],
      });
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(AndroidOutbox.channel, null),
    );

    await tester.pumpWidget(const MaterialApp(home: SafetyNetPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add asset'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Synthetic reserve');
    await tester.tap(find.text('Save asset'));
    await tester.pumpAndSettle();

    expect(find.text('Synthetic reserve'), findsOneWidget);
    expect(find.text('No valuation yet'), findsOneWidget);
  });

  testWidgets('asset groups keep currency totals and missing values separate', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(AndroidOutbox.channel, (call) async {
      expect(call.method, 'safetyNet');
      return {
        'assets': [
          {
            'asset_id': 'ready-egp',
            'label': 'Synthetic EGP reserve',
            'asset_type': 'savings',
            'availability': 'readily_available',
          },
          {
            'asset_id': 'ready-usd',
            'label': 'Synthetic USD reserve',
            'asset_type': 'savings',
            'availability': 'readily_available',
          },
          {
            'asset_id': 'investment',
            'label': 'Synthetic investment',
            'asset_type': 'investment',
            'availability': 'less_liquid',
          },
          {
            'asset_id': 'unvalued',
            'label': 'Synthetic unvalued asset',
            'asset_type': 'other',
            'availability': null,
          },
        ],
        'valuations': [
          {
            'asset_id': 'ready-egp',
            'valuation_date': '2026-11-30',
            'amount_minor': 90000,
            'currency': 'EGP',
          },
          {
            'asset_id': 'ready-usd',
            'valuation_date': '2026-11-30',
            'amount_minor': 2500,
            'currency': 'USD',
          },
          {
            'asset_id': 'investment',
            'valuation_date': '2026-11-29',
            'amount_minor': 0,
            'currency': 'USD',
          },
        ],
      };
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(AndroidOutbox.channel, null),
    );

    await tester.pumpWidget(const MaterialApp(home: SafetyNetPage()));
    await tester.pumpAndSettle();

    expect(find.text('Readily available'), findsOneWidget);
    expect(find.text('EGP 900.00 · USD 25.00'), findsOneWidget);
    expect(find.text('Less liquid'), findsOneWidget);
    expect(find.text('USD 0.00'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Synthetic unvalued asset'), 250);
    expect(find.text('No valuation yet'), findsOneWidget);
  });
}
