import 'package:flutter_test/flutter_test.dart';
import 'package:talker/installment_reminder_policy.dart';

void main() {
  test(
    'Cairo reminders, local acknowledgement and exact settlement stay independent',
    () {
      const first = (
        ledgerId: 'paired-ledger',
        dueId: '20000000-0000-4000-8000-000000000001',
      );
      const second = (
        ledgerId: 'paired-ledger',
        dueId: '20000000-0000-4000-8000-000000000002',
      );
      const otherLedger = (
        ledgerId: 'other-ledger',
        dueId: '20000000-0000-4000-8000-000000000001',
      );
      const advance = InstallmentReminderKind.advance;
      const dueDay = InstallmentReminderKind.dueDay;
      const check = InstallmentReminderKind.paymentNotFound;
      const defaults = InstallmentReminderPreferences(
        advanceEnabled: true,
        advanceDays: 3,
        dueDayEnabled: true,
        paymentCheckEnabled: true,
        graceDays: 7,
      );
      final due = DateTime.utc(2026, 12, 20);
      final now = DateTime.utc(2026, 12, 26, 22);
      final snoozedUntil = now.add(const Duration(hours: 5));

      final normal = evaluateInstallmentReminders(
        key: first,
        cairoDueDate: due,
        now: now,
        defaults: defaults,
        override: const InstallmentReminderPreferences(advanceDays: 2),
        delivered: {advance},
        snoozes: {advance: snoozedUntil},
      );
      expect(normal.reminders.map((r) => r.kind), [advance, dueDay, check]);
      expect(normal.reminders.first.cairoDate, DateTime.utc(2026, 12, 18));
      expect(normal.reminders.first.snoozedUntil, snoozedUntil);
      expect(normal.reminders.first.ready, false);
      expect(normal.reminders[1].ready, true);

      final later = evaluateInstallmentReminders(
        key: first,
        cairoDueDate: due,
        now: snoozedUntil,
        defaults: defaults,
        snoozes: {advance: snoozedUntil},
        dismissed: {dueDay},
        delivered: {check},
      );
      expect(later.reminders.single.kind, advance);
      expect(later.reminders.single.ready, true);

      const onlyCheck = InstallmentReminderPreferences(
        advanceEnabled: false,
        dueDayEnabled: false,
      );
      final fallback = evaluateInstallmentReminders(
        key: first,
        cairoDueDate: due,
        now: now,
        defaults: defaults,
        override: onlyCheck,
        verifiedSettlements: {second, otherLedger},
        syncUncertain: true,
      );
      expect(fallback.reminders.single.kind, check);
      expect(fallback.reminders.single.cairoDate, DateTime.utc(2026, 12, 27));
      expect(fallback.reminders.single.ready, true);
      expect(fallback.reminders.single.syncUncertain, true);
      expect(
        evaluateInstallmentReminders(
          key: first,
          cairoDueDate: due,
          now: now,
          defaults: defaults,
          override: onlyCheck,
          dismissed: {check},
          snoozes: {check: snoozedUntil},
        ).reminders,
        isEmpty,
      );

      final acknowledged = evaluateInstallmentReminders(
        key: first,
        cairoDueDate: due,
        now: now,
        defaults: defaults,
        override: onlyCheck,
        paidAcknowledged: true,
      );
      expect(acknowledged.reminders, isEmpty);
      expect(acknowledged.learningSignal, first);
      expect(acknowledged.cancelAll, false);

      final settled = evaluateInstallmentReminders(
        key: first,
        cairoDueDate: due,
        now: now,
        defaults: defaults,
        paidAcknowledged: true,
        snoozes: {advance: snoozedUntil},
        verifiedSettlements: {first},
      );
      expect(settled.cancelAll, true);
      expect(settled.reminders, isEmpty);
      expect(settled.learningSignal, isNull);
      expect(
        evaluateInstallmentReminders(
          key: first,
          cairoDueDate: due,
          now: now,
          defaults: defaults,
          verifiedSettlements: {first},
        ).cancelAll,
        true,
      );
    },
  );
}
