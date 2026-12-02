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
}
