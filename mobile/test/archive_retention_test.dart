import 'package:flutter_test/flutter_test.dart';
import 'package:talker/archive_retention.dart';

void main() {
  test('invalid approved receipt dates stay protected', () {
    expect(approvedReceiptArchiveDate('2026-02-31'), isNull);
    expect(approvedReceiptArchiveDate('2026-10'), isNull);
    expect(
      approvedReceiptArchiveDate('2026-02-28'),
      DateTime.utc(2026, 2, 28, 10),
    );
  });

  test('the three-month cutoff uses Cairo dates and clamps short months', () {
    expect(
      archiveCutoff(DateTime.utc(2024, 5, 31, 10)),
      DateTime.utc(2024, 2, 29),
    );
    expect(
      archiveCutoff(DateTime.utc(2025, 5, 31, 10)),
      DateTime.utc(2025, 2, 28),
    );
    expect(
      archiveCutoff(DateTime.utc(2026, 11, 30, 22, 30)),
      DateTime.utc(2026, 9, 1),
    );
    expect(
      archiveCutoff(DateTime.utc(2026, 1, 15, 10)),
      DateTime.utc(2025, 10, 15),
    );
  });

  test(
    'the cutoff day, unknown date, unsynced entry and open review stay protected',
    () {
      final now = DateTime.utc(2026, 12, 2, 10);
      bool eligible(
        DateTime? date, {
        bool synced = true,
        bool reviewed = true,
      }) => archiveEligible(
        recordedAt: date,
        now: now,
        fullySynced: synced,
        reviewResolved: reviewed,
      );
      final dayBefore = DateTime.utc(2026, 9, 1, 10);
      expect(eligible(dayBefore), isTrue);
      expect(eligible(DateTime.utc(2026, 9, 2, 10)), isFalse);
      expect(eligible(null), isFalse);
      expect(eligible(dayBefore, synced: false), isFalse);
      expect(eligible(dayBefore, reviewed: false), isFalse);
    },
  );

  test(
    'automatic transfers must satisfy both the Cairo time window and transport preference',
    () {
      const wifiOnly = ArchiveTransferPreferences(
        automatic: true,
        startMinute: 23 * 60,
        endMinute: 2 * 60,
      );
      const mobileAllowed = ArchiveTransferPreferences(
        automatic: true,
        allowMobileData: true,
        startMinute: 23 * 60,
        endMinute: 2 * 60,
      );
      const disabled = ArchiveTransferPreferences(
        startMinute: 23 * 60,
        endMinute: 2 * 60,
      );
      final midnightCairo = DateTime.utc(2026, 12, 1, 22);
      final endCairo = DateTime.utc(2026, 12, 2);
      expect(
        wifiOnly.allowsAutomaticTransfer(midnightCairo, ArchiveNetwork.wifi),
        isTrue,
      );
      expect(
        wifiOnly.allowsAutomaticTransfer(
          midnightCairo,
          ArchiveNetwork.mobileData,
        ),
        isFalse,
      );
      expect(
        mobileAllowed.allowsAutomaticTransfer(
          midnightCairo,
          ArchiveNetwork.mobileData,
        ),
        isTrue,
      );
      expect(
        mobileAllowed.allowsAutomaticTransfer(
          midnightCairo,
          ArchiveNetwork.offline,
        ),
        isFalse,
      );
      expect(
        mobileAllowed.allowsAutomaticTransfer(endCairo, ArchiveNetwork.wifi),
        isFalse,
      );
      expect(
        disabled.allowsAutomaticTransfer(midnightCairo, ArchiveNetwork.wifi),
        isFalse,
      );
    },
  );
}
