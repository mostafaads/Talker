import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker/archive_preferences_page.dart';
import 'package:talker/archive_retention.dart';

void main() {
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
    var removals = 0;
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
        case 'removeConfirmedUsbCopies':
          expectSync(call.arguments, {'origin': origin, 'batchId': batchId});
          removals++;
          saved = false;
          return 1;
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
    final remove = find.text('Remove verified phone copies');
    expect(remove, findsNothing);
    expect(removals, 0);

    validSignature = true;
    await open();
    await tester.ensureVisible(remove);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(removals, 0);
    await tester.ensureVisible(remove);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove from phone'));
    await tester.pumpAndSettle();
    expect(removals, 1);
    expect(remove, findsNothing);
    expect(find.text('Removed 1 archived phone copy'), findsOneWidget);
  });
}
