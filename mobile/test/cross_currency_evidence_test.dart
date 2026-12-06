import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker/cross_currency_evidence.dart';
import 'package:talker/cross_currency_evidence_page.dart';

const transaction = '45000000-0000-4000-8000-000000000001';
const token = 'synthetic-card-rate-token-aaaaaaaaaaaa';
const observation = <String, Object?>{
  'rate_kind': 'effective_card_rate',
  'base_currency': 'USD',
  'base_amount_minor': 1000,
  'base_minor_unit_exponent': 2,
  'quote_currency': 'EGP',
  'debit_amount_minor': 50000,
  'rate_quote_minor': 50000,
  'quote_minor_unit_exponent': 2,
  'quote_per_base': {'numerator': '50', 'denominator': '1'},
  'fee': null,
  'occurred_at': '2026-12-05T22:30:00Z',
  'cairo_day': '2026-12-06',
  'posted_on': '2026-12-07',
};

class _LoopbackHttp extends HttpOverrides {}

void main() {
  test('validates exact amount ratios, exponents, fees and Cairo day', () {
    final matched = CardRateObservation.fromResponse(observation);
    expect(formatEvidenceAmount(matched.receipt), 'USD 10.00');
    expect(formatEvidenceAmount(matched.debit), 'EGP 500.00');
    expect(matched.rateLabel, '50 EGP per USD');
    expect(matched.transactionDay, DateTime.utc(2026, 12, 6));
    expect(matched.postedDay, DateTime.utc(2026, 12, 7));

    final fee = CardRateObservation.fromResponse({
      ...observation,
      'rate_kind': 'observed_card_conversion',
      'debit_amount_minor': 51000,
      'fee': {
        'currency': 'EGP',
        'minor': 1000,
        'treatment': 'included_in_debit',
      },
    });
    expect(fee.rateLabel, '50 EGP per USD');
    expect(fee.fee?.included, isTrue);
    expect(formatEvidenceAmount(fee.debit), 'EGP 510.00');

    final yen = CardRateObservation.fromResponse({
      ...observation,
      'base_currency': 'JPY',
      'base_minor_unit_exponent': 0,
      'debit_amount_minor': 33333,
      'rate_quote_minor': 33333,
      'quote_per_base': {'numerator': '33333', 'denominator': '100000'},
    });
    expect(formatEvidenceAmount(yen.receipt), 'JPY 1000');
    expect(yen.rateLabel, '0.33333 EGP per JPY');
    expect(
      () => CardRateObservation.fromResponse({
        ...observation,
        'cairo_day': '2026-12-05',
      }),
      throwsFormatException,
    );
    expect(
      () => CardRateObservation.fromResponse({
        ...observation,
        'rate_quote_minor': 49999,
      }),
      throwsFormatException,
    );
  });

  test(
    'read is authenticated and preserves unlinked and old desktop states',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var calls = 0;
      server.listen((request) async {
        expect(request.method, 'GET');
        expect(
          request.uri.path,
          '/v2/transactions/$transaction/cross-currency-evidence',
        );
        expect(
          request.headers.value(HttpHeaders.authorizationHeader),
          'Bearer $token',
        );
        final step = calls++;
        if (step == 3) {
          request.response.statusCode = 404;
        } else {
          request.response.write(
            jsonEncode({
              'transaction_id': step == 2
                  ? '45000000-0000-4000-8000-000000000002'
                  : transaction,
              'observation': step == 1 ? null : observation,
            }),
          );
        }
        await request.response.close();
      });
      final api = CrossCurrencyEvidenceApi(
        Uri.parse('http://127.0.0.1:${server.port}'),
        token,
        debug: true,
      );
      Future<CardRateObservation?> load() => HttpOverrides.runWithHttpOverrides(
        () => api.read(transaction),
        _LoopbackHttp(),
      );
      expect((await load())?.rateLabel, '50 EGP per USD');
      expect(await load(), isNull);
      await expectLater(load(), throwsFormatException);
      await expectLater(
        load(),
        throwsA(
          isA<CrossCurrencyReadError>().having(
            (error) => error.status,
            'status',
            404,
          ),
        ),
      );
    },
  );

  testWidgets(
    'two amounts and the observed rate are visible on one transaction',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: CrossCurrencyEvidencePage(
            merchant: 'Synthetic Stream',
            load: () async => CardRateObservation.fromResponse(observation),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Synthetic Stream'), findsOneWidget);
      expect(find.text('USD 10.00'), findsOneWidget);
      expect(find.text('EGP 500.00 · Counted in Spending'), findsOneWidget);
      expect(find.text('50 EGP per USD'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Bank posting date'), 160);
      expect(find.text('Mon, Dec 7'), findsOneWidget);
    },
  );
}
