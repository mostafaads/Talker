import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker/installments_page.dart';
import 'package:talker/ledger.dart';

void main() {
  testWidgets(
    'shows supplied installment groups and fee results by Cairo period',
    (tester) async {
      final year = SpendingRange(
        DateTime.utc(2026),
        DateTime.utc(2026, 12, 31),
      );
      final now = DateTime.utc(2026, 12, 31, 10);
      final week = SpendingRange.forPeriod(SpendingPeriod.week, now);
      InstallmentPeriodResult? results(SpendingRange range) {
        if (range.start == year.start && range.end == year.end) {
          return (
            items: [
              (
                purchaseId: 'fixture-purchase',
                label: 'Synthetic purchase',
                currency: 'EGP',
                principalMinor: 40000,
                financingFeeMinor: 2000,
                totalPaidMinor: 42000,
              ),
              (
                purchaseId: 'second-purchase',
                label: 'Second synthetic purchase',
                currency: 'EGP',
                principalMinor: 50000,
                financingFeeMinor: 98000,
                totalPaidMinor: 148000,
              ),
            ],
            // Published #178 annual fee comparison fixture.
            fees: [
              (
                currency: 'EGP',
                feesPaidMinor: 100000,
                originalProductCostMinor: 1500000,
                extraPercent: '6.67',
                unresolvedFeePaymentCount: 0,
              ),
            ],
          );
        }
        if (range.start == week.start && range.end == week.end) {
          return (
            items: [],
            fees: [
              (
                currency: 'EGP',
                feesPaidMinor: 2000,
                originalProductCostMinor: null,
                extraPercent: null,
                unresolvedFeePaymentCount: 1,
              ),
            ],
          );
        }
        return null;
      }

      await tester.pumpWidget(
        MaterialApp(
          home: InstallmentsPage(
            period: SpendingPeriod.custom,
            range: year,
            now: () => now,
            resultFor: results,
          ),
        ),
      );
      expect(find.text('Synthetic purchase'), findsOneWidget);
      expect(find.text('Cleared principal'), findsNWidgets(2));
      expect(find.text('EGP 400.00'), findsOneWidget);
      expect(find.text('EGP 20.00'), findsOneWidget);
      expect(find.text('EGP 420.00'), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, 'Financing fees'));
      await tester.pumpAndSettle();
      expect(find.text('Paid extra in this period'), findsOneWidget);
      expect(find.text('6.67% extra'), findsOneWidget);
      expect(find.text('EGP 1,000.00'), findsOneWidget);

      await tester.tap(find.text('Week'));
      await tester.pumpAndSettle();
      expect(find.text('EGP 20.00'), findsOneWidget);
      expect(find.text('Unavailable'), findsNWidgets(2));
      expect(find.text('6.67% extra'), findsNothing);

      await tester.tap(find.text('Month'));
      await tester.pumpAndSettle();
      expect(find.text('Results unavailable for this period.'), findsOneWidget);
    },
  );
}
