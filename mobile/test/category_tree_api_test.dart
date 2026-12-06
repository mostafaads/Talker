import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:talker/category_tree_api.dart';

const nodeId = '9b392982-fe1c-4ce7-b8ff-594e8bb17063';
const revision = '7bdf0a1b-ce82-4e7f-941d-b9d9a05f6a41';
const decision = '120ea4c6-7035-4596-a196-b994143e4423';
const token = 'synthetic-category-tree-aaaaaaaaaaaa';

Map<String, Object?> change(
  String label, {
  bool archived = false,
  String version = revision,
}) => {
  'node': {
    'id': nodeId,
    'parent_id': null,
    'label': label,
    'legacy_category_id': 'groceries',
    'archived': archived,
  },
  'revision': version,
};

void main() {
  test(
    'loads changes in order, resets a stale cursor, and accepts exact decision replay',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var calls = 0;
      const body = {
        'action': 'archive',
        'approved': true,
        'node_id': nodeId,
        'expected_revision': revision,
      };
      server.listen((request) async {
        expect(
          request.headers.value(HttpHeaders.authorizationHeader),
          'Bearer $token',
        );
        final step = calls++;
        if (step < 4) {
          expect(request.method, 'GET');
          expect(request.uri.path, '/v1/category-tree');
          expect(request.uri.queryParameters['after'], switch (step) {
            1 => 'old/page?',
            3 => 'new/page?',
            _ => null,
          });
          if (step == 1) {
            request.response.statusCode = 409;
            request.response.write(
              jsonEncode({'error': 'cursor_reset_required'}),
            );
          } else {
            request.response.write(
              jsonEncode({
                'database_id': 'baa8e34553df4284b70ffefbc5c53e7d',
                'changes': [change(step == 0 ? 'Old name' : 'Food')],
                'next_cursor': step == 0 ? 'old/page?' : 'new/page?',
                'has_more': step != 3,
              }),
            );
          }
        } else if (step < 6) {
          expect(request.method, 'PUT');
          expect(request.uri.path, '/v1/category-tree-decisions/$decision');
          expect(jsonDecode(await utf8.decoder.bind(request).join()), body);
          request.response.statusCode = step == 4 ? 201 : 200;
          request.response.write(
            jsonEncode({
              'decision_id': decision,
              'action': 'archive',
              ...change('Food', archived: true, version: decision),
            }),
          );
        } else {
          request.response.statusCode = 404;
        }
        await request.response.close();
      });
      final api = CategoryTreeApi(
        Uri.parse('http://127.0.0.1:${server.port}'),
        token,
        debug: true,
      );
      expect((await api.load()).single.label, 'Food');
      await api.commit(decision, body);
      await api.commit(decision, body);
      await expectLater(
        api.load(),
        throwsA(
          isA<CategoryTreeError>().having(
            (error) => error.status,
            'status',
            404,
          ),
        ),
      );
    },
  );
}
