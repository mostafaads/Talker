import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker/category_tree_api.dart';
import 'package:talker/category_tree_page.dart';

class _CategoryApi extends CategoryTreeApi {
  _CategoryApi() : super(Uri.https('desktop.example.test'), 'a' * 32);

  final decisions = <Map<String, Object?>>[];

  @override
  Future<List<CategoryNode>> load() async => [];

  @override
  Future<void> commit(String decision, Map<String, Object?> body) async {
    decisions.add(Map.of(body));
  }
}

void main() {
  testWidgets(
    'creating a category needs an explicit fallback and confirmation',
    (tester) async {
      final api = _CategoryApi();
      await tester.pumpWidget(
        MaterialApp(
          home: CategoryTreePage(api: api, newId: () async => 'synthetic-id'),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> tap(Finder finder) async {
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tap(find.text('New category'));
      await tester.enterText(find.byType(TextFormField), 'Food');
      await tester.pumpAndSettle();
      final confirm = find.widgetWithText(FilledButton, 'Create category');
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tap(find.text('Cancel'));
      expect(api.decisions, isEmpty);

      await tap(find.text('New category'));
      await tester.enterText(find.byType(TextFormField), 'Food');
      await tap(find.byType(DropdownButtonFormField<String>));
      await tap(find.text('Groceries').last);
      await tap(confirm);
      expect(api.decisions.single, {
        'approved': true,
        'action': 'create',
        'expected_revision': null,
        'node_id': 'synthetic-id',
        'parent_id': null,
        'label': 'Food',
        'legacy_category_id': 'groceries',
      });
    },
  );
}
