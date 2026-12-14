import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker/archive_preferences_page.dart';
import 'package:talker/archive_retention.dart';
import 'package:talker/sync.dart' show AndroidOutbox;

void main() {
  testWidgets('scheduled backup consent stays separate for each desktop', (
    tester,
  ) async {
    const channel = MethodChannel('test.talker/automatic-ledger-backup');
    const first = 'https://first.example.test';
    const second = 'https://second.example.test';
    final messenger = tester.binding.defaultBinaryMessenger;
    var active = first;
    final stored = <String, bool>{};
    final writes = <(String, bool)>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      return switch (call.method) {
        'archivePreferences' => {'startMinute': 540, 'endMinute': 600},
        'approvedArchiveCandidates' => [],
        'stagedLedgerArchive' => 1,
        'verifiedLedgerReturn' ||
        'usbDesktopFingerprint' ||
        'loadUsbSavedReturn' => null,
        _ => throw StateError(call.method),
      };
    });
    messenger.setMockMethodCallHandler(AndroidOutbox.channel, (call) async {
      final origin = call.arguments['origin'] as String;
      if (origin != active) return null;
      switch (call.method) {
        case 'ledgerArchiveAutomatic':
          return stored[origin] ?? false;
        case 'setLedgerArchiveAutomatic':
          final enabled = call.arguments['enabled'] as bool;
          stored[origin] = enabled;
          writes.add((origin, enabled));
          return true;
        default:
          throw StateError(call.method);
      }
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      messenger.setMockMethodCallHandler(AndroidOutbox.channel, null);
    });

    final option = find.widgetWithText(
      SwitchListTile,
      'Scheduled ledger backups',
    );
    Future<void> open(String origin) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        MaterialApp(
          home: ArchivePreferencesPage(
            channel: channel,
            origin: origin,
            desktopToken: '',
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(option, 120);
      await tester.pumpAndSettle();
    }

    SwitchListTile control() => tester.widget<SwitchListTile>(option);
    await open(first);
    expect(control().value, isFalse);
    expect(find.textContaining(first), findsOneWidget);
    expect(find.textContaining('older than three months'), findsOneWidget);
    expect(find.textContaining('aren’t available yet'), findsOneWidget);
    await tester.tap(option);
    await tester.pumpAndSettle();
    expect(control().value, isTrue);

    active = second;
    await open(second);
    expect(find.textContaining(second), findsOneWidget);
    expect(control().value, isFalse);
    expect(writes, [(first, true)]);

    active = first;
    await open(first);
    expect(control().value, isTrue);
    await tester.tap(option);
    await tester.pumpAndSettle();
    expect(control().value, isFalse);
    expect(writes, [(first, true), (first, false)]);
    expect(find.text('Copy for USB'), findsOneWidget);

    await open(second);
    expect(control().value, isFalse);
    expect(control().onChanged, isNull);
    expect(find.textContaining('Save this desktop in Sync'), findsOneWidget);
  });

  testWidgets('a late read for the previous desktop cannot show its consent', (
    tester,
  ) async {
    const channel = MethodChannel('test.talker/automatic-ledger-switch');
    const first = 'https://first.example.test';
    const second = 'https://second.example.test';
    final firstReply = Completer<bool>();
    final secondReply = Completer<bool>();
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'archivePreferences'
          ? {'startMinute': -1, 'endMinute': -1}
          : null,
    );
    messenger.setMockMethodCallHandler(AndroidOutbox.channel, (call) {
      expect(call.method, 'ledgerArchiveAutomatic');
      return call.arguments['origin'] == first
          ? firstReply.future
          : secondReply.future;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      messenger.setMockMethodCallHandler(AndroidOutbox.channel, null);
    });

    Future<void> show(String origin) async {
      await tester.pumpWidget(
        MaterialApp(
          home: ArchivePreferencesPage(channel: channel, origin: origin),
        ),
      );
      await tester.pumpAndSettle();
    }

    final option = find.widgetWithText(
      SwitchListTile,
      'Scheduled ledger backups',
    );
    await show(first);
    await show(second);
    firstReply.complete(true);
    await tester.pumpAndSettle();
    var control = tester.widget<SwitchListTile>(option);
    expect(control.value, isFalse);
    expect(control.onChanged, isNull);
    secondReply.complete(false);
    await tester.pumpAndSettle();
    control = tester.widget<SwitchListTile>(option);
    expect(control.value, isFalse);
    expect(control.onChanged, isNotNull);
  });

  testWidgets(
    'preparing a ledger archive skips an older expense under correction',
    (tester) async {
      const channel = MethodChannel('test.talker/archive-review');
      const origin = 'https://fixture.example.test';
      const transaction = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        return switch (call.method) {
          'archivePreferences' => {'startMinute': -1, 'endMinute': -1},
          'approvedArchiveCandidates' => [],
          'stagedLedgerArchive' ||
          'verifiedLedgerReturn' ||
          'usbDesktopFingerprint' ||
          'loadUsbSavedReturn' => null,
          _ => throw StateError(call.method),
        };
      });
      messenger.setMockMethodCallHandler(AndroidOutbox.channel, (call) async {
        switch (call.method) {
          case 'cashFlowStatement':
            expectSync(call.arguments, {'endpoint': origin});
            return {
              'complete': true,
              'records': [
                jsonEncode({
                  'transaction_id': transaction,
                  'event_id': 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
                  'kind': 'expense',
                  'label': 'Synthetic expense',
                  'occurred_at': '2020-01-01T12:00:00Z',
                  'currency': 'EGP',
                  'amount_minor': 4200,
                  'time_zone': 'Africa/Cairo',
                  'status': 'confirmed',
                  'category_id': 'uncategorized',
                }),
              ],
            };
          case 'pendingCategoryCorrections':
            expectSync(call.arguments, {'origin': origin});
            return [transaction];
          default:
            throw StateError(call.method);
        }
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        messenger.setMockMethodCallHandler(AndroidOutbox.channel, null);
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: ArchivePreferencesPage(
            channel: channel,
            origin: origin,
            desktopToken: '',
          ),
        ),
      );
      await tester.pumpAndSettle();
      final prepare = find.text('Prepare');
      await tester.ensureVisible(prepare);
      await tester.tap(prepare);
      await tester.pumpAndSettle();
      expect(
        find.text('There are no older ledger transactions ready to archive.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'a ledger return reports confirmation only after native verification',
    (tester) async {
      const channel = MethodChannel('test.talker/ledger-return');
      const origin = 'https://fixture.example.test';
      const verifiedAt = '2026-12-03T12:00:00Z';
      var verified = false;
      var attempts = 0;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'archivePreferences':
            return {'startMinute': -1, 'endMinute': -1, 'mobileData': false};
          case 'approvedArchiveCandidates':
            return [];
          case 'usbDesktopFingerprint':
            return 'a' * 64;
          case 'loadUsbSavedReturn':
            return null;
          case 'stagedLedgerArchive':
            return 2;
          case 'verifiedLedgerReturn':
            return verified ? verifiedAt : null;
          case 'chooseUsbLedgerReturn':
            expectSync(call.arguments, {'origin': origin});
            attempts++;
            if (attempts == 1) return null;
            if (attempts == 2) {
              throw PlatformException(code: 'USB_LEDGER_RETURN');
            }
            verified = true;
            return verifiedAt;
          default:
            throw StateError(call.method);
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      Future<void> open() async {
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(
          const MaterialApp(
            home: ArchivePreferencesPage(
              channel: channel,
              origin: origin,
              desktopToken: '',
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      const label = 'Ledger archive confirmed by desktop';
      final action = find.text('Verify ledger confirmation');
      await open();
      for (var attempt = 1; attempt <= 3; attempt++) {
        await tester.ensureVisible(action);
        await tester.tap(action);
        await tester.pumpAndSettle();
        expect(attempts, attempt);
        expect(find.text(label), attempt == 3 ? findsOneWidget : findsNothing);
      }
      await open();
      expect(find.text(label), findsOneWidget);
    },
  );

  testWidgets(
    'USB preparation uses only the selected desktop and dated receipts',
    (tester) async {
      const channel = MethodChannel('test.talker/usb-export');
      const origin = 'https://fixture.example.test';
      final cutoff = archiveCutoff(DateTime.now());
      final older = cutoff.subtract(const Duration(days: 1));
      String day(DateTime date) => date.toIso8601String().substring(0, 10);
      final messenger = tester.binding.defaultBinaryMessenger;
      var prepares = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'archivePreferences':
            return {'startMinute': -1, 'endMinute': -1, 'mobileData': false};
          case 'approvedArchiveCandidates':
            expectSync(call.arguments, {'origin': origin});
            return [
              {'receiptDate': day(older)},
              {'receiptDate': day(cutoff)},
              {'receiptDate': '2026-02-31'},
            ];
          case 'prepareUsbArchive':
            expectSync(call.arguments, {'origin': origin});
            prepares++;
            return prepares == 1 ? null : 'Talker Archive synthetic';
          default:
            throw StateError(call.method);
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        const MaterialApp(
          home: ArchivePreferencesPage(channel: channel, origin: origin),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('1 dated receipt eligible'), findsOneWidget);
      await tester.tap(find.text('Prepare USB folder'));
      await tester.pumpAndSettle();
      expect(find.textContaining('USB folder ready'), findsNothing);
      await tester.tap(find.text('Prepare USB folder'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Talker Archive synthetic'), findsOneWidget);
      expect(prepares, 2);
    },
  );

  testWidgets(
    'pairing only pins a checked fingerprint after explicit confirmation',
    (tester) async {
      const channel = MethodChannel('test.talker/usb-pairing');
      const origin = 'https://fixture.example.test';
      final fixture = File(
        '../tests/fixtures/usb_desktop_identity.json',
      ).readAsStringSync();
      final messenger = tester.binding.defaultBinaryMessenger;
      String? pinned;
      var confirmations = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'archivePreferences':
            return {'startMinute': -1, 'endMinute': -1, 'mobileData': false};
          case 'approvedArchiveCandidates':
            return [];
          case 'usbDesktopFingerprint':
            return pinned;
          case 'chooseUsbDesktopIdentity':
            return fixture;
          case 'validateUsbDesktopIdentity':
            return true;
          case 'confirmUsbDesktopIdentity':
            expectSync(call.arguments['origin'], origin);
            pinned = call.arguments['keyId'] as String;
            confirmations++;
            return true;
          default:
            throw StateError(call.method);
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        const MaterialApp(
          home: ArchivePreferencesPage(channel: channel, origin: origin),
        ),
      );
      await tester.pumpAndSettle();
      final pair = find.text('Pair USB desktop identity');
      await tester.ensureVisible(pair);
      await tester.tap(pair);
      await tester.pumpAndSettle();
      expect(find.text('Compare desktop fingerprint'), findsOneWidget);
      expect(confirmations, 0);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(confirmations, 0);
      await tester.tap(pair);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fingerprint matches'));
      await tester.pumpAndSettle();
      expect(confirmations, 1);
      expect(pinned, hasLength(64));
    },
  );

  testWidgets('a saved return is reverified when Archive settings reopens', (
    tester,
  ) async {
    const channel = MethodChannel('test.talker/usb-proof');
    const origin = 'https://fixture.example.test';
    const batchId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
    const transfer = '33333333-3333-4333-8333-333333333333';
    final key = 'a' * 64;
    final member = {
      'transfer_id': transfer,
      'evidence_id': '44444444-4444-4444-8444-444444444444',
      'byte_count': 42,
      'sha256': 'b' * 64,
    };
    final envelope = jsonEncode({
      'payload_b64': base64Encode(
        utf8.encode(
          jsonEncode({
            'type': 'talker.usb.receipt.v1',
            'key_id': key,
            'receipt': {
              'manifest': member,
              'verified_at': '2026-12-02T12:00:00Z',
            },
          }),
        ),
      ),
      'signature_b64': 'AQ==',
    });
    final candidate = {
      'batch': jsonEncode({
        'type': 'talker.usb.batch.v1',
        'batch_id': batchId,
        'members': [member],
      }),
      'keyId': key,
      'publicKey': 'AQ==',
      'files': {'$transfer.receipt.json': envelope},
    };
    var saved = false;
    var validSignature = true;
    var verifications = 0;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'archivePreferences':
          return {'startMinute': -1, 'endMinute': -1, 'mobileData': false};
        case 'approvedArchiveCandidates':
          return [];
        case 'usbDesktopFingerprint':
          return key;
        case 'loadUsbSavedReturn':
          return saved ? candidate : null;
        case 'chooseUsbReturn':
          return candidate;
        case 'verifyUsbArchiveSignature':
          verifications++;
          return validSignature;
        case 'saveUsbVerifiedReturn':
          expectSync(call.arguments['batchId'], batchId);
          expectSync(call.arguments['files'], candidate['files']);
          saved = true;
          return true;
        default:
          throw StateError(call.method);
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Future<void> open() async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        const MaterialApp(
          home: ArchivePreferencesPage(channel: channel, origin: origin),
        ),
      );
      await tester.pumpAndSettle();
    }

    await open();
    expect(find.text('1 desktop receipt verified'), findsNothing);
    final button = find.text('Verify USB return folder');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(saved, isTrue);
    expect(find.text('1 desktop receipt verified'), findsOneWidget);
    expect(verifications, 1);

    await open();
    expect(verifications, 2);
    expect(find.text('1 desktop receipt verified'), findsOneWidget);

    validSignature = false;
    await open();
    expect(verifications, 3);
    expect(find.text('1 desktop receipt verified'), findsNothing);
  });
}
