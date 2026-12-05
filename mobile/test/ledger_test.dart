import 'package:flutter_test/flutter_test.dart';
import 'package:talker/ledger.dart';

LedgerEntry item(String id, DateTime date, int amount, String status) =>
    LedgerEntry(
      eventId: id,
      occurredAt: date,
      timeZone: ledgerTimeZone,
      merchant: 'Synthetic shop',
      amountMinor: amount,
      currency: 'EGP',
      categoryId: 'groceries',
      source: 'manual_cash',
      status: status,
    );

void main() {
  test('day and month use Cairo midnight, including summer time', () {
    final november = SpendingRange.forPeriod(
      SpendingPeriod.month,
      DateTime.utc(2026, 11, 30, 21, 59),
    );
    expect(november.contains(DateTime.utc(2026, 11, 30, 21, 59)), isTrue);
    expect(november.contains(DateTime.utc(2026, 11, 30, 22)), isFalse);

    final july = SpendingRange.forPeriod(
      SpendingPeriod.day,
      DateTime.utc(2026, 7, 5, 21, 30),
    );
    expect(july.start, DateTime.utc(2026, 7, 6));
    expect(july.contains(DateTime.utc(2026, 7, 5, 20, 59)), isFalse);
    expect(july.contains(DateTime.utc(2026, 7, 5, 21)), isTrue);
  });

  test('week starts Monday and a custom range includes the end date', () {
    final week = SpendingRange.forPeriod(
      SpendingPeriod.week,
      DateTime.utc(2026, 11, 28),
    );
    expect(week.start, DateTime.utc(2026, 11, 23));
    expect(week.end, DateTime.utc(2026, 11, 29));

    final custom = SpendingRange(DateTime(2026, 11, 29), DateTime(2026, 12, 2));
    expect(custom.contains(DateTime.utc(2026, 12, 2, 21, 59)), isTrue);
    expect(custom.contains(DateTime.utc(2026, 12, 2, 22)), isFalse);
  });

  test('period totals separate confirmed, queued, and blocked amounts', () {
    final today = DateTime.utc(2026, 11, 30, 12);
    final range = SpendingRange.forPeriod(SpendingPeriod.day, today);
    final summary = SpendingSummary([
      item('a', today, 29705, 'confirmed'),
      item('b', today, 100, 'queued'),
      item('c', today, 50, 'blocked'),
      item('d', today, 99999, 'declined'),
      item('e', today.subtract(const Duration(days: 1)), 400, 'confirmed'),
    ], range);
    expect(summary.confirmed, 29705);
    expect(summary.queued, 100);
    expect(summary.blocked, 50);
    expect(summary.byCategory, {'groceries': 29705});
    expect(summary.queuedByCategory, {'groceries': 100});
    expect(summary.entries.length, 4);
    expect(egp(-129705), 'EGP -1,297.05');
  });
}
