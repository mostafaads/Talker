import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:talker/category_review_api.dart';

void main() {
  test(
    'reads category state and preserves decision identity across replay',
    () async {
      final fixture =
          jsonDecode(
                File(
                  '../tests/fixtures/category_correction.json',
                ).readAsStringSync(),
              )
              as Map;
      final exchanges = fixture['exchanges'] as Map;
      final expected = [
        'initial',
        'correction',
        'peer_suggestion',
        'stale_revision',
        'undo',
        'replay_correction',
        'peer_after_undo',
      ].iterator;
      final ids = fixture['ids'] as Map;
      const token = 'synthetic-category-token-aaaaaaaaaaaaaa';
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        expect(expected.moveNext(), true);
        final step = exchanges[expected.current] as Map;
        expect(request.method, step['method']);
        expect(request.uri.path, step['path']);
        expect(
          request.headers.value(HttpHeaders.authorizationHeader),
          'Bearer $token',
        );
        if (request.method == 'PUT') {
          expect(
            jsonDecode(await utf8.decoder.bind(request).join()),
            step['request'],
          );
        }
        request.response.statusCode = step['response']['status'] as int;
        request.response.write(jsonEncode(step['response']['body']));
        await request.response.close();
      });
      final client = CategoryReviewApi(
        Uri.parse('http://127.0.0.1:${server.port}'),
        token,
        debug: true,
      );
      final target = ids['tx'] as String;
      final peer = ids['peer'] as String;
      Future<void> send(String step, String id) => client.send(
        ids[id] as String,
        jsonEncode(exchanges[step]['request']),
      );
      expect((await client.load(target)).categoryId, 'uncategorized');
      await send('correction', 'correct');
      final suggestion = await client.load(peer);
      expect(suggestion.categoryId, 'uncategorized');
      expect(suggestion.suggestion, (
        categoryId: 'groceries',
        ruleVersion: ids['correct'],
      ));
      await expectLater(
        send('stale_revision', 'stale'),
        throwsA(
          isA<CategoryRequestError>().having(
            (error) => error.reload,
            'reload',
            true,
          ),
        ),
      );
      await send('undo', 'undo');
      await send('correction', 'correct');
      expect((await client.load(peer)).suggestion, isNull);
      expect(expected.moveNext(), false);
    },
  );
}
