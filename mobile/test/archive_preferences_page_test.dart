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
}
