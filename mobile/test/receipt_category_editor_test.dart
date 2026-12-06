import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker/receipt_analysis_api.dart';
import 'package:talker/receipt_category_editor.dart';

const _decision = 'ca528b31-f77a-407f-82b6-1482d056f761';
const _rule = 'aa5889f8-1f7a-40e6-9ad6-bc1deab58724';

class _LearningApi extends ReceiptAnalysisApi {
  _LearningApi() : super(Uri.https('desktop.example.test'), 'a' * 32);

  final writes =
      <({String decision, ReceiptLearningState state, String? category})>[];
  final state = (
    item: const {'merchant': 'synthetic market', 'product': 'Chocolate'},
    revision: _rule,
    rule: _rule,
    category: 'groceries',
  );
  bool loseReply = false;

  @override
  Future<ReceiptLearningState?> readLearning(
    ReceiptCategoryIdentity identity,
  ) async => state;

  @override
  Future<void> applyLearning({
    required String decision,
    required ReceiptLearningState state,
    String? category,
  }) async {
    writes.add((decision: decision, state: state, category: category));
    if (loseReply) {
      loseReply = false;
      throw const FormatException('lost acknowledgement');
    }
  }
}

void main() {
  testWidgets(
    'local correction writes no rule, Remember retries exactly, and Undo is explicit',
    (tester) async {
      final api = _LearningApi();
      var ids = 0;
      ReceiptCategoryEdit? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              return TextButton(
                onPressed: () async =>
                    result = await showDialog<ReceiptCategoryEdit>(
                      context: context,
                      builder: (_) => ReceiptCategoryEditor(
                        title: 'Chocolate',
                        currentCategory: 'shopping',
                        api: api,
                        identity: (
                          barcode: null,
                          product: 'Chocolate',
                          merchant: 'synthetic market',
                        ),
                        newDecision: () async {
                          ids++;
                          return _decision;
                        },
                      ),
                    ),
                child: const Text('Review item'),
              );
            },
          ),
        ),
      );

      Future<void> tap(String label) async {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      await tap('Review item');
      await tap('Apply to this draft');
      expect(result, (category: 'shopping', learningChanged: false));
      expect(api.writes, isEmpty);

      await tap('Review item');
      api.loseReply = true;
      await tap('Remember for future receipts');
      expect(api.writes.single.category, 'shopping');
      await tap('Retry desktop change');
      expect(api.writes[1], api.writes[0]);
      expect(ids, 1);
      expect(result, (category: 'shopping', learningChanged: true));

      await tap('Review item');
      await tap('Undo remembered category');
      expect(api.writes.last.category, isNull);
      expect(api.writes.last.state.rule, _rule);
      expect(result, (category: null, learningChanged: true));
    },
  );
}
