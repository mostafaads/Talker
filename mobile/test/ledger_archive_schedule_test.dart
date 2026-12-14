import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:talker/archive_client.dart';
import 'package:talker/archive_retention.dart';
import 'package:talker/cash_flow.dart';
import 'package:talker/ledger_archive_schedule.dart';
import 'package:talker/sync.dart' show CashFlowStatement;

void main() {
  const origin = 'https://fixture.example.test';
  const otherOrigin = 'https://other.example.test';
  final fixture =
      jsonDecode(
            File(
              '../tests/fixtures/ledger_archive_bundle.json',
            ).readAsStringSync(),
          )
          as Map;
  final manifestFields = fixture['manifest'] as Map;
  final manifest = ArchiveManifest(
    manifestFields['transfer_id'] as String,
    manifestFields['evidence_id'] as String,
    manifestFields['byte_count'] as int,
    manifestFields['sha256'] as String,
  );
  final records = (fixture['bundle']['records'] as List).cast<Map>();
  final ids = records.map((row) => row['transaction_id'] as String).toList();
  CashFlowRecord confirmed(Map row, {String? day}) => CashFlowRecord.fromMap({
    ...row,
    'label': 'Synthetic record',
    'occurred_at': '${day ?? row['cairo_date']}T10:00:00Z',
    'status': 'confirmed',
    'time_zone': 'Africa/Cairo',
    if (row['kind'] == 'expense') 'category_id': 'uncategorized',
    if (row['kind'] == 'income')
      'income_source_id': 'bc4f61df-598e-4b1d-ade4-c725daff6372',
  });
  final entries = records.map(confirmed).toList();
  const daytime = ArchiveTransferPreferences(
    automatic: true,
    startMinute: 9 * 60,
    endMinute: 10 * 60,
  );
  final now = DateTime.utc(2026, 12, 14, 7, 30);
  late ArchiveTransferPreferences? preferences;
  late StagedLedgerArchive? pendingBundle;
  late CashFlowStatement? statement;
  late Set<String>? pendingCategoryCorrections;

  setUp(() {
    preferences = daytime;
    pendingBundle = StagedLedgerArchive(
      origin: origin,
      manifest: manifest,
      transactionIds: ids,
    );
    statement = (entries: entries, complete: true);
    pendingCategoryCorrections = {};
  });

  StagedLedgerArchive? select({
    String endpoint = origin,
    DateTime? at,
    ArchiveNetwork network = ArchiveNetwork.wifi,
  }) => chooseScheduledLedgerArchive(
    origin: endpoint,
    now: at ?? now,
    network: network,
    preferences: preferences,
    pendingBundle: pendingBundle,
    statement: statement,
    pendingCategoryCorrections: pendingCategoryCorrections,
  );

  test('a saved time window alone does not opt in', () {
    expect(select(), same(pendingBundle));
    preferences = const ArchiveTransferPreferences(
      startMinute: 9 * 60,
      endMinute: 10 * 60,
    );
    expect(select(), isNull);
  });

  test(
    'missing or zero-length schedules defer even with an eligible bundle',
    () {
      preferences = null;
      expect(select(), isNull);
      preferences = const ArchiveTransferPreferences(
        automatic: true,
        startMinute: 9 * 60,
        endMinute: 9 * 60,
      );
      expect(select(), isNull);
    },
  );

  test('the same Cairo start uses the seasonal UTC offset', () {
    expect(select(at: DateTime.utc(2026, 10, 26, 5, 59, 59)), isNull);
    expect(select(at: DateTime.utc(2026, 10, 26, 6)), same(pendingBundle));
    expect(select(at: DateTime.utc(2026, 12, 14, 6, 59, 59)), isNull);
    expect(select(at: DateTime.utc(2026, 12, 14, 7)), same(pendingBundle));
    expect(select(at: DateTime.utc(2026, 12, 14, 8)), isNull);
  });

  test('an overnight window includes its start and excludes its end', () {
    preferences = const ArchiveTransferPreferences(
      automatic: true,
      startMinute: 23 * 60,
      endMinute: 2 * 60,
    );
    expect(select(at: DateTime.utc(2026, 12, 13, 20, 59, 59)), isNull);
    expect(select(at: DateTime.utc(2026, 12, 13, 21)), same(pendingBundle));
    expect(select(at: DateTime.utc(2026, 12, 13, 22)), same(pendingBundle));
    expect(
      select(at: DateTime.utc(2026, 12, 13, 23, 59, 59)),
      same(pendingBundle),
    );
    expect(select(at: DateTime.utc(2026, 12, 14)), isNull);
  });

  test('mobile data needs separate permission and offline always defers', () {
    expect(select(), same(pendingBundle));
    expect(select(network: ArchiveNetwork.mobileData), isNull);
    preferences = const ArchiveTransferPreferences(
      automatic: true,
      allowMobileData: true,
      startMinute: 9 * 60,
      endMinute: 10 * 60,
    );
    expect(select(network: ArchiveNetwork.mobileData), same(pendingBundle));
    expect(select(network: ArchiveNetwork.offline), isNull);
  });

  test(
    'selects only the same origin and keeps manifest and membership fixed',
    () {
      expect(select(endpoint: otherOrigin), isNull);
      final membership = [...ids];
      final frozen = pendingBundle = StagedLedgerArchive(
        origin: origin,
        manifest: manifest,
        transactionIds: membership,
      );
      membership.clear();
      expect(() => frozen.transactionIds.clear(), throwsUnsupportedError);
      expect(select(), same(frozen));
      expect(frozen.transactionIds, ids);
      expect(select()?.manifest, same(manifest));
      expect(select()?.manifest.toJson(), manifestFields);
      pendingBundle = null;
      expect(select(), isNull);
    },
  );

  test('a frozen member under review defers the whole bundle until sync', () {
    const unrelated = 'c54ffbe4-ae3e-4047-861c-bf608d2e5f47';
    pendingCategoryCorrections = {ids.first, unrelated};
    expect(select(), isNull);
    expect(pendingBundle?.transactionIds, ids);
    pendingCategoryCorrections = {unrelated};
    expect(select(), same(pendingBundle));
    pendingCategoryCorrections = null;
    expect(select(), isNull);
  });

  test('every frozen member needs a confirmed row dated before the cutoff', () {
    statement = null;
    expect(select(), isNull);
    statement = (entries: entries, complete: false);
    expect(select(), isNull);
    statement = (entries: [entries.last], complete: true);
    expect(select(), isNull);
    statement = (
      entries: [
        confirmed(records.first, day: '2026-09-14'),
        entries.last,
      ],
      complete: true,
    );
    expect(select(), isNull);
  });
}
