import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker/main.dart';
import 'package:talker/sync.dart';

class MemoryOutbox implements Outbox {
  final entries = <(String, int)>[];

  @override
  Future<void> enqueue(String merchant, int amount) async {
    entries.add((merchant, amount));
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
  Future<List<QueueRow>> due() async => [];

  @override
  Future<void> acknowledge(String id) async =>
      throw StateError('Unexpected ack');

  @override
  Future<void> fail(String id, int retryAt, String error, bool blocked) async =>
      throw StateError('Unexpected failure');
}

void main() {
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
    await tester.tap(find.text('Save expense'));
    await tester.pump();
    expect(outbox.entries, isEmpty);
    expect(find.text('Enter a merchant name'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).at(0), 'Synthetic store');
    await tester.enterText(find.byType(TextFormField).at(1), '297.05');
    await tester.ensureVisible(find.text('Save expense'));
    await tester.tap(find.text('Save expense'));
    await tester.pumpAndSettle();
    expect(outbox.entries, [('Synthetic store', 29705)]);
    expect(find.text('Queued expenses: 1'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
