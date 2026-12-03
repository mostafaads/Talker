import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker/ledger.dart';
import 'package:talker/main.dart';
import 'package:talker/sync.dart';

class MemoryOutbox implements Outbox {
  final entries = <LedgerEntry>[];

  @override
  Future<void> enqueue(String merchant, int amount, String categoryId) async {
    entries.add(
      LedgerEntry(
        eventId: '3f2410b1-0a65-47dd-8ccf-e0ed8f0b8790',
        occurredAt: DateTime.now().toUtc(),
        timeZone: ledgerTimeZone,
        merchant: merchant,
        amountMinor: amount,
        currency: 'EGP',
        categoryId: categoryId,
        source: 'manual_cash',
        status: 'queued',
      ),
    );
  }

  @override
  Future<QueueStatus> status() async => (
    queued: entries.length,
    blocked: 0,
    bytes: 4096,
    lastSync: null,
    error: null,
  );

  @override
  Future<List<QueueRow>> due({bool includeCategorized = true}) async => [];

  @override
  Future<List<LedgerEntry>> ledger() async => List.of(entries);

  @override
  Future<String?> ledgerCursor(String endpoint) async => null;

  @override
  Future<void> applyLedgerPage(
    String endpoint,
    String? cursor,
    List<LedgerEntry> records, {
    bool replace = false,
  }) async => throw StateError('Unexpected download');

  @override
  Future<void> acknowledge(String id, String transactionId) async =>
      throw StateError('Unexpected ack');

  @override
  Future<void> fail(String id, int retryAt, String error, bool blocked) async =>
      throw StateError('Unexpected failure');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final font = FontLoader('DM Sans')
      ..addFont(rootBundle.load('assets/fonts/DM-Sans.ttf'));
    await font.load();
  });

  testWidgets(
    'spending and transactions fit a compact phone with larger text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      final outbox = MemoryOutbox();
      await outbox.enqueue('Synthetic market', 264875, 'groceries');
      await tester.pumpWidget(TalkerApp(outbox: outbox));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Add expense'), findsOneWidget);
      expect(find.text('Awaiting desktop sync · EGP 2,648.75'), findsOneWidget);
      await tester.tap(find.text('Transactions').last);
      await tester.pumpAndSettle();
      expect(find.text('Synthetic market'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test('EGP parsing keeps exact integer piastres', () {
    expect(parseEgp(' 297.05 '), 29705);
    expect(parseEgp('500'), 50000);
    expect(parseEgp('0.1'), 10);
    expect(parseEgp('9999999.99'), 999999999);
    for (final value in ['0', '-1', '1e3', '1.001', '10000000', '1,00']) {
      expect(parseEgp(value), isNull, reason: value);
    }
  });

  test('retry delay grows and caps at five minutes', () {
    expect(retryDelay(0), const Duration(seconds: 5));
    expect(retryDelay(5), const Duration(seconds: 160));
    expect(retryDelay(6), const Duration(minutes: 5));
    expect(retryDelay(99), const Duration(minutes: 5));
  });

  test('only debug supports cleartext loopback', () {
    expect(desktopEndpoint('http://127.0.0.1:8765', debug: true), isNotNull);
    expect(desktopEndpoint('http://127.0.0.1:8765', debug: false), isNull);
    expect(desktopEndpoint('http://192.168.1.1', debug: true), isNull);
    expect(
      desktopEndpoint('https://talker.example:8765/', debug: false),
      isNotNull,
    );
    expect(
      desktopEndpoint('https://user@talker.example', debug: false),
      isNull,
    );
    expect(
      desktopEndpoint('https://talker.example/path', debug: false),
      isNull,
    );
  });

  testWidgets('cash entry validates and queues while desktop is unavailable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final outbox = MemoryOutbox();
    await tester.pumpWidget(TalkerApp(outbox: outbox));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add expense'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save expense'));
    await tester.pump();
    expect(outbox.entries, isEmpty);
    expect(find.text('Enter a merchant name'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).at(0), 'Synthetic store');
    await tester.enterText(find.byType(TextFormField).at(1), '297.05');
    await tester.tap(find.text('Uncategorized'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Groceries').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save expense'));
    await tester.tap(find.text('Save expense'));
    await tester.pumpAndSettle();
    expect(outbox.entries.single.merchant, 'Synthetic store');
    expect(outbox.entries.single.amountMinor, 29705);
    expect(outbox.entries.single.categoryId, 'groceries');
    expect(find.text('Awaiting desktop sync · EGP 297.05'), findsOneWidget);
    await tester.tap(find.text('Transactions').last);
    await tester.pumpAndSettle();
    expect(find.text('Synthetic store'), findsOneWidget);
    expect(find.textContaining('Groceries · Awaiting sync'), findsOneWidget);
    await tester.tap(find.text('Day'));
    await tester.pumpAndSettle();
    expect(find.text('Synthetic store'), findsOneWidget);
    await tester.tap(find.text('Sync'));
    await tester.pumpAndSettle();
    expect(find.text('Queued expenses: 1'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
