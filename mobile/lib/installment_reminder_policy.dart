import 'ledger.dart' show cairoDay;

typedef DueReminderKey = ({String ledgerId, String dueId});

enum InstallmentReminderKind { advance, dueDay, paymentNotFound }

/// Null fields inherit when used as an override. An unset global flag is off.
class InstallmentReminderPreferences {
  const InstallmentReminderPreferences({
    this.advanceEnabled,
    this.advanceDays,
    this.dueDayEnabled,
    this.paymentCheckEnabled,
    this.graceDays,
  });

  final bool? advanceEnabled;
  final int? advanceDays;
  final bool? dueDayEnabled;
  final bool? paymentCheckEnabled;
  final int? graceDays;
}

typedef InstallmentReminder = ({
  InstallmentReminderKind kind,
  DateTime cairoDate,
  DateTime? snoozedUntil,
  bool ready,
  bool syncUncertain,
});

/// Evaluates one due occurrence. Retain verified settlement keys and local
/// reminder actions across restarts before calling this policy again.
({
  DueReminderKey key,
  bool cancelAll,
  DueReminderKey? learningSignal,
  List<InstallmentReminder> reminders,
})
evaluateInstallmentReminders({
  required DueReminderKey key,
  required DateTime cairoDueDate,
  required DateTime now,
  required InstallmentReminderPreferences defaults,
  InstallmentReminderPreferences override =
      const InstallmentReminderPreferences(),
  Set<DueReminderKey> verifiedSettlements = const {},
  Set<InstallmentReminderKind> delivered = const {},
  Set<InstallmentReminderKind> dismissed = const {},
  Map<InstallmentReminderKind, DateTime> snoozes = const {},
  bool paidAcknowledged = false,
  bool syncUncertain = false,
}) {
  if (verifiedSettlements.contains(key)) {
    return (
      key: key,
      cancelAll: true,
      learningSignal: null,
      reminders: const [],
    );
  }

  final reminders = <InstallmentReminder>[];
  final due = DateTime.utc(
    cairoDueDate.year,
    cairoDueDate.month,
    cairoDueDate.day,
  );
  final today = cairoDay(now);
  void add(InstallmentReminderKind kind, int dayOffset) {
    if (dismissed.contains(kind)) return;
    final check = kind == InstallmentReminderKind.paymentNotFound;
    final snooze = check ? null : snoozes[kind];
    if (snooze == null && delivered.contains(kind)) return;
    final date = due.add(Duration(days: dayOffset));
    reminders.add((
      kind: kind,
      cairoDate: date,
      snoozedUntil: snooze,
      ready: !today.isBefore(date) && (snooze == null || !now.isBefore(snooze)),
      syncUncertain: check && syncUncertain,
    ));
  }

  final advanceDays = override.advanceDays ?? defaults.advanceDays;
  if ((override.advanceEnabled ?? defaults.advanceEnabled) == true &&
      advanceDays != null &&
      advanceDays > 0) {
    add(InstallmentReminderKind.advance, -advanceDays);
  }
  if ((override.dueDayEnabled ?? defaults.dueDayEnabled) == true) {
    add(InstallmentReminderKind.dueDay, 0);
  }
  final graceDays = override.graceDays ?? defaults.graceDays;
  if ((override.paymentCheckEnabled ?? defaults.paymentCheckEnabled) == true &&
      graceDays != null &&
      graceDays >= 0 &&
      !paidAcknowledged) {
    add(InstallmentReminderKind.paymentNotFound, graceDays);
  }
  return (
    key: key,
    cancelAll: false,
    learningSignal: paidAcknowledged ? key : null,
    reminders: List.unmodifiable(reminders),
  );
}
