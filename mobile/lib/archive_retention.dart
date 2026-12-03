import 'dart:math';

import 'ledger.dart';

enum ArchiveNetwork { offline, wifi, mobileData }

DateTime archiveCutoff(DateTime now) {
  final today = cairoDay(now);
  final month = DateTime.utc(today.year, today.month - 3);
  final lastDay = DateTime.utc(month.year, month.month + 1, 0).day;
  return DateTime.utc(month.year, month.month, min(today.day, lastDay));
}

bool archiveEligible({
  required DateTime? recordedAt,
  required DateTime now,
  required bool fullySynced,
  required bool reviewResolved,
}) =>
    recordedAt != null &&
    fullySynced &&
    reviewResolved &&
    cairoDay(recordedAt).isBefore(archiveCutoff(now));

class ArchiveTransferPreferences {
  const ArchiveTransferPreferences({
    this.automatic = false,
    this.allowMobileData = false,
    required this.startMinute,
    required this.endMinute,
  }) : assert(startMinute >= 0 && startMinute < 24 * 60),
       assert(endMinute >= 0 && endMinute < 24 * 60);

  factory ArchiveTransferPreferences.fromPlatform(Map<String, Object?> values) {
    final start = values['startMinute'] as int;
    final end = values['endMinute'] as int;
    return ArchiveTransferPreferences(
      automatic: values['automaticLedger'] == true,
      allowMobileData: values['mobileData'] == true,
      startMinute: start < 0 ? 0 : start,
      endMinute: end < 0 ? 0 : end,
    );
  }

  final bool automatic;
  final bool allowMobileData;
  final int startMinute;
  final int endMinute;

  bool allowsWirelessTransfer(ArchiveNetwork network) =>
      network == ArchiveNetwork.wifi ||
      (network == ArchiveNetwork.mobileData && allowMobileData);

  bool allowsAutomaticTransfer(DateTime now, ArchiveNetwork network) {
    if (!automatic || !allowsWirelessTransfer(network)) return false;
    return isInWindow(now);
  }

  bool get hasWindow => startMinute != endMinute;

  bool isInWindow(DateTime now) {
    final minute = cairoMinuteOfDay(now);
    return startMinute <= endMinute
        ? minute >= startMinute && minute < endMinute
        : minute >= startMinute || minute < endMinute;
  }
}

DateTime? approvedReceiptArchiveDate(String value) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return null;
  final date = DateTime.tryParse('${value}T00:00:00Z');
  if (date == null || !date.toIso8601String().startsWith('${value}T')) {
    return null;
  }
  return cairoNoon(date);
}
