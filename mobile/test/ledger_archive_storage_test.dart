import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker/archive_retention.dart';
import 'package:talker/ledger_archive_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test.talker/ledger-archive-storage');
  const storage = LedgerArchiveStorage(channel: channel);
  const origin = 'https://fixture.example.test';
  const otherOrigin = 'https://other.example.test';
  const transaction = '6baf8223-2476-4533-8476-8351500451bf';
  final manifest = {
    'transfer_id': 'c9053222-2e2d-4b38-9a97-b949a29c6b56',
    'evidence_id': 'a509d15a-cd9d-4f96-aebf-7023be5ad455',
    'byte_count': 547,
    'sha256':
        'e4de6d682ff5fa51adf9f4b8e244f58e80d723f13513aab29aefe0a9dd0700fb',
  };
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'a missing opt-in stays off and an incomplete window is absent',
    () async {
      var end = 120;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'ledgerArchiveExecutionState');
        if (call.arguments['origin'] == otherOrigin) return null;
        return {'startMinute': 60, 'endMinute': end, 'network': 'wifi'};
      });
      final state = (await storage.readState(origin))!;
      expect(state.preferences?.automatic, false);
      expect(state.network, ArchiveNetwork.wifi);
      expect(state.statement, isNull);
      end = -1;
      expect((await storage.readState(origin))?.preferences, isNull);
      expect(await storage.readState(otherOrigin), isNull);
    },
  );

  test(
    'the origin-scoped state includes confirmed rows and pending corrections',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.arguments, {'origin': origin});
        return {
          'automatic': true,
          'startMinute': 60,
          'endMinute': 120,
          'mobileData': true,
          'network': 'mobileData',
          'statement': {
            'complete': true,
            'records': [
              jsonEncode({
                'event_id': '349ba190-8a84-4cb0-bd72-97d4970c2d5e',
                'transaction_id': transaction,
                'kind': 'expense',
                'category_id': 'groceries',
                'label': 'Synthetic expense',
                'status': 'confirmed',
                'time_zone': 'Africa/Cairo',
                'occurred_at': '2026-07-24T10:00:00Z',
                'currency': 'EGP',
                'amount_minor': 2375,
              }),
            ],
          },
          'pendingCorrections': [transaction],
        };
      });
      final state = (await storage.readState(origin))!;
      expect(state.preferences?.automatic, true);
      expect(state.preferences?.allowMobileData, true);
      expect(state.network, ArchiveNetwork.mobileData);
      expect(state.statement?.complete, true);
      expect(state.statement?.entries.single.transactionId, transaction);
      expect(state.pendingCategoryCorrections, {transaction});
    },
  );

  test(
    'rejects a source for a different desktop or an invalid manifest',
    () async {
      var returnedOrigin = otherOrigin;
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => {
          'origin': returnedOrigin,
          'manifest': jsonEncode({...manifest, 'unexpected': true}),
        },
      );
      await expectLater(storage.loadPending(origin), throwsFormatException);
      returnedOrigin = origin;
      await expectLater(storage.loadPending(origin), throwsFormatException);
    },
  );

  test(
    'passes the frozen manifest and verified UTC time to private storage',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.arguments['origin'], origin);
        switch (call.method) {
          case 'setLedgerArchiveAutomatic':
            expect(call.arguments['enabled'], true);
            return true;
          case 'pendingLedgerWirelessUpload':
            return {
              'origin': origin,
              'path': 'private/ledger-bundle.json',
              'manifest': jsonEncode(manifest),
              'transactionIds': [transaction],
            };
          case 'saveLedgerWirelessReceipt':
            expect(jsonDecode(call.arguments['manifest'] as String), manifest);
            expect(call.arguments['verifiedAt'], '2026-12-14T07:00:00.000Z');
            return true;
          default:
            throw StateError(call.method);
        }
      });
      expect(await storage.setAutomatic(origin, enabled: true), true);
      final source = (await storage.loadPending(origin))!;
      expect(source.file.path, 'private/ledger-bundle.json');
      expect(source.bundle.transactionIds, [transaction]);
      expect(
        await storage.saveVerified(
          source.bundle,
          DateTime.utc(2026, 12, 14, 7),
        ),
        true,
      );
      await expectLater(
        storage.saveVerified(source.bundle, DateTime(2026)),
        throwsFormatException,
      );
    },
  );
}
