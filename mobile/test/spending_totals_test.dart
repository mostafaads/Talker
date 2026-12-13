import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker/ledger.dart';
import 'package:talker/spending_api.dart';
import 'package:talker/spending_view.dart';

const food = '31000000-0000-4000-8000-000000000001';
const treats = '31000000-0000-4000-8000-000000000002';
const chocolate = '31000000-0000-4000-8000-000000000003';
const token = 'synthetic-spending-token-aaaaaaaaaaaa';

class _LoopbackHttp extends HttpOverrides {}

const sharedDay = {
  'start': '2026-12-06',
  'end': '2026-12-06',
  'time_zone': 'Africa/Cairo',
  'currencies': {
    'EGP': {
      'total_minor': 2800,
      'legacy_totals': {'groceries': 1800, 'shopping': 1000},
      'node_totals': {
        food: {'direct_minor': 0, 'total_minor': 1800},
        treats: {'direct_minor': 300, 'total_minor': 1800},
        chocolate: {'direct_minor': 1500, 'total_minor': 1500},
      },
    },
    'USD': {
      'total_minor': 700,
      'legacy_totals': {'groceries': 700},
      'node_totals': {},
    },
    'EUR': {
      'total_minor': 500,
      'legacy_totals': {'groceries': 500},
      'node_totals': {},
    },
  },
};

SpendingRange day(int date) =>
    SpendingRange(DateTime.utc(2026, 12, date), DateTime.utc(2026, 12, date));

void main() {
  test(
    'authenticates Cairo date queries and distinguishes empty and older desktop results',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final queries = <String>[];
      server.listen((request) async {
        expect(request.uri.path, '/v2/spending-summary');
        expect(
          request.headers.value(HttpHeaders.authorizationHeader),
          'Bearer $token',
        );
        final start = request.uri.queryParameters['start']!;
        expect(request.uri.queryParameters['end'], start);
        queries.add(start);
        if (start == '2026-12-08') {
          request.response.statusCode = 404;
        } else {
          request.response.write(
            jsonEncode(
              start == '2026-12-06'
                  ? sharedDay
                  : {
                      'start': start,
                      'end': start,
                      'time_zone': 'Africa/Cairo',
                      'currencies': {},
                    },
            ),
          );
        }
        await request.response.close();
      });
      final api = SpendingApi(
        Uri.parse('http://127.0.0.1:${server.port}'),
        token,
        debug: true,
      );
      Future<SpendingTotals> load(int date) =>
          HttpOverrides.runWithHttpOverrides(
            () => api.load(day(date)),
            _LoopbackHttp(),
          );
      final totals = (await load(6)).byCurrency;
      expect(totals['EGP']?.total, 2800);
      expect(totals['EGP']?.nodes[treats], (direct: 300, total: 1800));
      expect((await load(7)).byCurrency, isEmpty);
      expect(
        () => SpendingTotals.fromResponse(sharedDay, day(5)),
        throwsFormatException,
      );
      await expectLater(
        load(8),
        throwsA(
          isA<SpendingRequestError>().having(
            (error) => error.status,
            'status',
            404,
          ),
        ),
      );
      expect(queries, ['2026-12-06', '2026-12-07', '2026-12-08']);
    },
  );

  testWidgets('uses desktop totals once and keeps queued spending separate', (
    tester,
  ) async {
    LedgerEntry local(String status, int amount) => LedgerEntry(
      eventId: food,
      occurredAt: DateTime.utc(2026, 12, 6, 12),
      timeZone: ledgerTimeZone,
      merchant: 'Synthetic expense',
      amountMinor: amount,
      currency: 'EGP',
      categoryId: 'groceries',
      source: 'manual_cash',
      status: status,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SpendingView(
            showHistory: false,
            period: SpendingPeriod.day,
            range: day(6),
            summary: SpendingSummary([
              local('confirmed', 9900),
              local('queued', 200),
            ], day(6)),
            desktopTotals: SpendingTotals.fromResponse(sharedDay, day(6)),
            expenseNodes: const {
              food: (
                id: food,
                parent: null,
                label: 'Food',
                fallback: 'groceries',
                archived: false,
                revision: food,
              ),
              treats: (
                id: treats,
                parent: food,
                label: 'Treats',
                fallback: 'groceries',
                archived: false,
                revision: treats,
              ),
              chocolate: (
                id: chocolate,
                parent: treats,
                label: 'Chocolate',
                fallback: 'groceries',
                archived: true,
                revision: chocolate,
              ),
            },
            category: null,
            onSelectPeriod: (_) {},
            onOpenHistory: ([id]) {},
            onOpenSafetyNet: () {},
            onOpenCashFlow: () {},
            onReviewCategory: (_) {},
            localError: false,
          ),
        ),
      ),
    );
    expect(find.text('EGP 28.00'), findsOneWidget);
    expect(find.text('USD 7.00'), findsWidgets);
    expect(find.text('EUR 5.00'), findsWidgets);
    expect(find.text('Awaiting desktop sync · EGP 2.00'), findsOneWidget);
      final tile = find.text('Custom categories');
    await tester.scrollUntilVisible(
      tile,
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(tile);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Food / Treats / Chocolate'),
      140,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Food / Treats / Chocolate'), findsOneWidget);
    expect(find.text('EGP 15.00 · Archived'), findsOneWidget);
    expect(find.text('EGP 18.00 · Direct EGP 3.00'), findsOneWidget);
  });
}
