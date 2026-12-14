import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:talker/receipt_analysis_api.dart';

const _session = '58697106-6ff7-4f91-8414-bcf7ab6f1802';
const _photo = 'e36679b0-7f56-4c61-96b3-b9c76aecd520';

void main() {
  test(
    'v2 absence falls back only on reads, never on an approved write',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final routes = <String>[];
      const identity = (barcode: '20012342', product: null, merchant: null);
      const node = 'aa5889f8-1f7a-40e6-9ad6-bc1deab58724';
      const decision = 'ca528b31-f77a-407f-82b6-1482d056f761';
      server.listen((request) async {
        routes.add(request.uri.path);
        final input = jsonDecode(await utf8.decoder.bind(request).join());
        if (request.uri.path == '/v1/receipt-item-category-suggestions') {
          request.response.write(
            jsonEncode({
              'currency': 'EGP',
              'status': 'suggested',
              'proposed_label': null,
              'suggestion': {'category_id': 'groceries'},
            }),
          );
        } else if (request.uri.path == '/v2/receipt-item-suggestions') {
          request.response.write(
            jsonEncode({'revision': null, 'suggestion': null}),
          );
        } else {
          if (request.method == 'PUT') {
            expect(input, {
              'action': 'remember',
              'approved': true,
              'learn': true,
              'item': {'barcode': '20012342'},
              'expected_revision': null,
              'category_id': 'groceries',
              'category_node_id': node,
            });
          }
          request.response.statusCode = 404;
        }
        await request.response.close();
      });
      final api = ReceiptAnalysisApi(
        Uri.parse('http://127.0.0.1:${server.port}'),
        'a' * 32,
        debug: true,
        categoryAware: true,
      );
      expect((await api.suggestCategory(identity, 'EGP'))?.node, isNull);
      expect(
        (await api.suggestCategory(identity, 'EGP'))?.category,
        'groceries',
      );
      final state = (await api.readLearning(identity))!;
      await expectLater(
        api.applyLearning(
          decision: decision,
          state: state,
          category: 'groceries',
          node: node,
        ),
        throwsA(
          isA<ReceiptAnalysisException>().having(
            (error) => error.status,
            'status',
            404,
          ),
        ),
      );
      expect(routes, [
        '/v2/receipt-item-category-suggestions',
        '/v1/receipt-item-category-suggestions',
        '/v1/receipt-item-category-suggestions',
        '/v2/receipt-item-suggestions',
        '/v2/receipt-item-decisions/$decision',
      ]);
    },
  );

  test(
    'learning chooses the active identity and sends explicit versioned decisions',
    () async {
      const prior = 'aa5889f8-1f7a-40e6-9ad6-bc1deab58724';
      const decision = 'ca528b31-f77a-407f-82b6-1482d056f761';
      const item = {'merchant': 'synthetic market', 'product': 'Chocolate'};
      const rule = {'category_id': 'groceries', 'rule_version': prior};
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var calls = 0;
      server.listen((request) async {
        final input = jsonDecode(await utf8.decoder.bind(request).join());
        final call = calls++;
        if (call < 2) {
          expect(request.method, 'POST');
          expect(request.uri.path, '/v1/receipt-item-suggestions');
          expect(input, {
            'item': call == 0 ? const {'barcode': '20012342'} : item,
          });
          request.response.write(
            jsonEncode({
              'revision': call == 0 ? null : prior,
              'suggestion': call == 0 ? null : rule,
            }),
          );
        } else {
          expect(request.method, 'PUT');
          expect(request.uri.path, '/v1/receipt-item-decisions/$decision');
          final undo = call == 4;
          expect(input, {
            'item': item,
            'expected_revision': prior,
            'approved': true,
            'action': undo ? 'undo' : 'remember',
            if (undo) 'undo_decision_id': prior else 'category_id': 'shopping',
            if (!undo) 'learn': true,
          });
          request.response.statusCode = switch (call) {
            3 => 200,
            4 => 409,
            _ => 201,
          };
          request.response.write(
            jsonEncode({
              'decision_id': decision,
              'revision': decision,
              'action': 'remember',
              'suggestion': {
                'category_id': 'shopping',
                'rule_version': decision,
              },
            }),
          );
        }
        await request.response.close();
      });
      final api = ReceiptAnalysisApi(
        Uri.parse('http://127.0.0.1:${server.port}'),
        'a' * 32,
        debug: true,
      );
      final state = (await api.readLearning((
        barcode: '20012342',
        product: 'Chocolate',
        merchant: 'synthetic market',
      )))!;
      expect(state.item, item);
      expect(
        (state.category, state.revision, state.rule),
        ('groceries', prior, prior),
      );
      await api.applyLearning(
        decision: decision,
        state: state,
        category: 'shopping',
      );
      await api.applyLearning(
        decision: decision,
        state: state,
        category: 'shopping',
      );
      await expectLater(
        api.applyLearning(decision: decision, state: state),
        throwsA(
          isA<ReceiptAnalysisException>().having(
            (e) => e.status,
            'status',
            409,
          ),
        ),
      );
    },
  );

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
        node: null,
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
        node: null,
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
