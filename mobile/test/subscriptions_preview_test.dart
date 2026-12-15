import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker/subscriptions_preview.dart';

void main() {
  testWidgets(
    'shows supplied Cairo due dates and passes frequency combinations',
    (tester) async {
      SubscriptionOccurrence row(String id, int day) => (
        id: id,
        label: id,
        dueOn: DateTime.utc(2026, 12, day),
        amountMinor: null,
        currency: null,
      );
      // #187's checked December occurrences, in the supplied result order.
      final weekly = [row('weekly-1', 21), row('weekly-2', 28)];
      final monthly = row('monthly-dec', 31);
      await tester.pumpWidget(
        MaterialApp(
          home: SubscriptionsPreview(
            now: DateTime.utc(2026, 11, 30, 22, 15),
            lastSelectableDate: DateTime.utc(2027, 12, 31),
            occurrencesFor: (range, frequencies) {
              expect(range.start, DateTime.utc(2026, 12, 1));
              expect(range.end, DateTime.utc(2026, 12, 31));
              return [
                if (frequencies == null ||
                    frequencies.contains(SubscriptionFrequency.weekly))
                  ...weekly,
                if (frequencies == null ||
                    frequencies.contains(SubscriptionFrequency.monthly))
                  monthly,
              ];
            },
          ),
        ),
      );
      expect(find.text('weekly-1'), findsOneWidget);
      expect(find.text('weekly-2'), findsOneWidget);
      expect(find.text('monthly-dec'), findsOneWidget);
      await tester.tap(find.text('Yearly'));
      await tester.pumpAndSettle();
      expect(
        find.text('No confirmed subscription dates in this selection.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Weekly'));
      await tester.pumpAndSettle();
      expect(find.text('weekly-2'), findsOneWidget);
      expect(find.text('monthly-dec'), findsNothing);
      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();
      expect(find.text('monthly-dec'), findsOneWidget);
      await tester.tap(find.text('Custom dates'));
      await tester.pumpAndSettle();
      expect(find.byType(DateRangePickerDialog), findsOneWidget);
    },
  );
}
