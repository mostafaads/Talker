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

  final bool automatic;
  final bool allowMobileData;
  final int startMinute;
  final int endMinute;

  bool allowsWirelessTransfer(ArchiveNetwork network) =>
      network == ArchiveNetwork.wifi ||
      (network == ArchiveNetwork.mobileData && allowMobileData);

  bool allowsAutomaticTransfer(DateTime now, ArchiveNetwork network) {
    if (!automatic || !allowsWirelessTransfer(network)) return false;
    final minute = cairoMinuteOfDay(now);
    return startMinute <= endMinute
        ? minute >= startMinute && minute < endMinute
        : minute >= startMinute || minute < endMinute;
  }
}
