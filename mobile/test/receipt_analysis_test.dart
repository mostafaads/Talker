import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:talker/receipt_analysis_api.dart';

const _session = '58697106-6ff7-4f91-8414-bcf7ab6f1802';
const _photo = 'e36679b0-7f56-4c61-96b3-b9c76aecd520';

void main() {
  test(
    'removes payment and contact text and keeps a valid labeled barcode',
    () {
      const raw =
          'Card number: 4111 1111 1111 1111\n'
          'رقم الهاتف ٠١٢٣٤٥٦٧٨٩٠\n'
          'Chocolate 5.00 EUR [barcode: 4006381333931]\n'
          'Customer name: Synthetic Contact\n'
          'Account: TEST001\n'
          'Notes example@example.test ٤١١١ ١١١١ ١١١١ ١١١١\n'
          'Total 5.00 EUR';
      expect(
        redactReceiptText(raw),
        'Chocolate 5.00 EUR [barcode: 4006381333931]\n'
        'Notes [REDACTED] [REDACTED]\nTotal 5.00 EUR',
      );
      expect(redactReceiptText(redactReceiptText(raw)), redactReceiptText(raw));
    },
  );

  test(
    'approved redacted text uses the existing analysis request and reads the draft',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      const token = 'synthetic-receipt-analysis-aaaaaaaaaaaa';
      const text = 'Chocolate 5.00 EUR\nTotal 10.00 EUR';
      var calls = 0;
      var valid = true;
      server.listen((request) async {
        calls++;
        expect(request.method, 'POST');
        expect(request.uri.path, '/v1/receipt-sessions/analyze');
        expect(
          request.headers.value(HttpHeaders.authorizationHeader),
          'Bearer $token',
        );
        expect(jsonDecode(await utf8.decoder.bind(request).join()), {
          'redacted': true,
          'session': {
            'schema_version': 1,
            'approved': true,
            'session_id': _session,
            'source': 'camera_photo',
            'expected_segments': 1,
            'segments': [
              {
                'segment_id': _photo,
                'ordinal': 1,
                'view': 'auto',
                'start_row': null,
                'text': text,
              },
            ],
          },
        });
        request.response.write(
          jsonEncode({
            'schema_version': 1,
            'session_id': valid ? _session : _photo,
            'source': 'camera_photo',
            'draft': {
              'currency': 'EUR',
              'total_minor': 1000,
              'items': [
                {
                  'description': 'Chocolate',
                  'barcode': '20012342',
                  'amount_minor': 500,
                  'category': 'groceries',
                  'subcategory': 'sweets',
                },
              ],
              'reconciliation': {'total_remainder_minor': 500},
            },
            'issues': [
              {'code': 'alignment_uncertain'},
            ],
            'view_suggestions': [
              {'segment_id': _photo, 'ordinal': 1, 'suggested_view': null},
            ],
            'suggestions': [
              {
                'currency': 'EUR',
                'changes': [
                  {'action': 'add', 'amount_minor': 500},
                ],
              },
            ],
          }),
        );
        await request.response.close();
      });
      final api = ReceiptAnalysisApi(
        Uri.parse('http://127.0.0.1:${server.port}'),
        token,
        debug: true,
      );
      Future<ReceiptAnalysisDraft> send(String input) => api.analyze(
        session: _session,
        source: 'camera_photo',
        segments: [(id: _photo, view: 'auto', text: input)],
      );
      await expectLater(
        send('Card number: 4111 1111 1111 1111'),
        throwsA(isA<ReceiptAnalysisException>()),
      );
      expect(calls, 0);
      final draft = await send(text);
      expect(draft.currency, 'EUR');
      expect(draft.remainder, 500);
      expect(draft.items.single.description, 'Chocolate');
      expect(receiptCategoryIdentity(draft.items.single), (
        barcode: '20012342',
        product: 'Chocolate',
        merchant: null,
      ));
      expect(draft.views.single.view, isNull);
      expect(draft.corrections.single.single, (action: 'add', amount: 500));
      valid = false;
      await expectLater(send(text), throwsFormatException);
    },
  );

  test('merchant context comes from one consistent approved heading', () {
    List<ReceiptAnalysisSegment> segments(String text) => [
      (id: _photo, view: 'auto', text: text),
    ];
    expect(approvedReceiptMerchant(segments('Synthetic Hardware')), isNull);
    expect(
      approvedReceiptMerchant(segments('Merchant: test@example.test')),
      isNull,
    );
    expect(
      approvedReceiptMerchant(segments('Merchant: Hardware\nالمتجر: Sports')),
      isNull,
    );
    expect(
      approvedReceiptMerchant(
        segments('Merchant: Synthetic  Hardware\nالمتجر: synthetic hardware'),
      ),
      'synthetic hardware',
    );
  });

  test(
    'category lookup skips private text and sends only the identity',
    () async {
      expect(
        receiptCategoryIdentity((
          description: 'office@example.test',
          barcode: null,
          category: null,
          subcategory: null,
          amount: 500,
        )),
        isNull,
      );
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      const token = 'synthetic-receipt-analysis-aaaaaaaaaaaa';
      final api = ReceiptAnalysisApi(
        Uri.parse('http://127.0.0.1:${server.port}'),
        token,
        debug: true,
      );
      const identity = (
        barcode: '20012342',
        product: 'Unfamiliar wording',
        merchant: 'synthetic hardware',
      );
      var statusCode = 200;
      var result = <String, Object?>{
        'currency': 'EGP',
        'status': 'suggested',
        'suggestion': {'category_id': 'groceries'},
        'proposed_label': null,
      };
      server.listen((request) async {
        expect(request.method, 'POST');
        expect(request.uri.path, '/v1/receipt-item-category-suggestions');
        expect(
          request.headers.value(HttpHeaders.authorizationHeader),
          'Bearer $token',
        );
        expect(jsonDecode(await utf8.decoder.bind(request).join()), {
          'item': {
            'barcode': '20012342',
            'product': 'Unfamiliar wording',
            'merchant': 'synthetic hardware',
          },
          'currency': 'EGP',
        });
        request.response.statusCode = statusCode;
        request.response.write(jsonEncode(result));
        await request.response.close();
      });
      expect(await api.suggestCategory(identity, 'EGP'), (
        status: 'suggested',
        category: 'groceries',
        label: null,
      ));
      result = {
        'currency': 'EGP',
        'status': 'category_gap',
        'suggestion': null,
        'proposed_label': 'Workshops',
      };
      expect(await api.suggestCategory(identity, 'EGP'), (
        status: 'category_gap',
        category: null,
        label: 'Workshops',
      ));
      result['currency'] = 'USD';
      await expectLater(
        api.suggestCategory(identity, 'EGP'),
        throwsFormatException,
      );
      statusCode = 404;
      expect(await api.suggestCategory(identity, 'EGP'), isNull);
    },
  );
}
