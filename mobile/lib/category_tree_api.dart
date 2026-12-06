import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'ledger.dart';
import 'sync.dart' show desktopEndpoint, AndroidOutbox;

typedef CategoryNode = ({
  String id,
  String? parent,
  String label,
  String fallback,
  bool archived,
  String revision,
});

String categoryNodePath(CategoryNode node, Map<String, CategoryNode> nodes) {
  final path = [node.label];
  var parent = node.parent;
  while (parent != null && path.length < 8) {
    final ancestor = nodes[parent];
    if (ancestor == null) break;
    path.insert(0, ancestor.label);
    parent = ancestor.parent;
  }
  return path.join(' / ');
}

String expenseCategoryLabel(
  LedgerCategory choice,
  Map<String, CategoryNode> nodes,
) {
  final node = nodes[choice.node];
  return node != null && node.fallback == choice.fallback
      ? categoryNodePath(node, nodes)
      : categoryLabel(choice.fallback);
}

List<LedgerCategory> expenseCategoryChoices(Map<String, CategoryNode> nodes) {
  final active = nodes.values.where((node) => !node.archived).toList()
    ..sort(
      (a, b) => categoryNodePath(
        a,
        nodes,
      ).toLowerCase().compareTo(categoryNodePath(b, nodes).toLowerCase()),
    );
  return [
    for (final id in categories.keys) (fallback: id, node: null),
    for (final node in active) (fallback: node.fallback, node: node.id),
  ];
}

class CategoryTreeError implements Exception {
  const CategoryTreeError(this.status, this.code);
  final int status;
  final String? code;

  String get message => switch (code) {
    'category_tree_active_children' =>
      'Archive this category’s subcategories first.',
    'category_tree_label_conflict' => 'That name already exists at this level.',
    _ => switch (status) {
      401 => 'The desktop rejected the sync token.',
      404 =>
        'This desktop does not have the category or support category management.',
      409 =>
        'The desktop could not apply this change. Review the refreshed categories.',
      400 => 'The desktop rejected the category details.',
      _ => 'The desktop could not confirm the category change.',
    },
  };
}

class CategoryTreeApi {
  CategoryTreeApi(this.endpoint, this.token, {bool debug = false}) {
    if (desktopEndpoint(endpoint.toString(), debug: debug) == null ||
        !RegExp(r'^[!-~]{32,}$').hasMatch(token)) {
      throw const CategoryTreeError(401, null);
    }
  }

  final Uri endpoint;
  final String token;

  Future<Map<String, CategoryNode>> loadForExpenses() async {
    final origin = {'origin': endpoint.origin};
    try {
      final nodes = await load();
      final raw = jsonEncode([
        for (final node in nodes)
          {
            'node': {
              'id': node.id,
              'parent_id': node.parent,
              'label': node.label,
              'legacy_category_id': node.fallback,
              'archived': node.archived,
            },
            'revision': node.revision,
          },
      ]);
      try {
        await AndroidOutbox.channel.invokeMethod<void>('expenseCategoryTree', {
          ...origin,
          'value': raw.length <= 240000 ? raw : '[]',
        });
      } on PlatformException {
        // A usable online tree does not depend on the phone's cache.
      } on MissingPluginException {
        // The native cache is only available on Android.
      }
      return {for (final node in nodes) node.id: node};
    } on CategoryTreeError catch (error) {
      if (error.status == 401 || error.status == 404) return {};
      return readExpenseCache(endpoint);
    } on Exception {
      return readExpenseCache(endpoint);
    }
  }

  static Future<Map<String, CategoryNode>> readExpenseCache(
    Uri endpoint,
  ) async {
    try {
      final raw = await AndroidOutbox.channel.invokeMethod<String>(
        'expenseCategoryTree',
        {'origin': endpoint.origin},
      );
      if (raw == null) return {};
      final data = jsonDecode(raw);
      if (data is! List) return {};
      final nodes = <String, CategoryNode>{};
      for (final item in data) {
        if (item is! Map) return {};
        final node = _readNode(item['node'], item['revision']);
        nodes[node.id] = node;
      }
      return nodes;
    } on Exception {
      return {};
    }
  }

  Future<List<CategoryNode>> load() async {
    final nodes = <String, CategoryNode>{};
    final cursors = <String>{};
    String? database, after;
    var restarted = false;
    while (true) {
      late final Map page;
      try {
        page = await _request(
          'GET',
          Uri(
            path: '/v1/category-tree',
            queryParameters: {if (after != null) 'after': after},
          ),
        );
      } on CategoryTreeError catch (error) {
        if (error.code != 'cursor_reset_required' ||
            after == null ||
            restarted) {
          rethrow;
        }
        restarted = true;
        after = database = null;
        nodes.clear();
        cursors.clear();
        continue;
      }
      final source = page['database_id'];
      final changes = page['changes'];
      final next = page['next_cursor'];
      final more = page['has_more'];
      if (source is! String ||
          !RegExp(r'^[0-9a-f]{32}$').hasMatch(source) ||
          (database != null && source != database) ||
          changes is! List ||
          changes.length > 200 ||
          next is! String ||
          next.isEmpty ||
          more is! bool ||
          (more && (changes.isEmpty || !cursors.add(next)))) {
        throw const FormatException('Invalid category tree page');
      }
      database = source;
      for (final change in changes) {
        if (change is! Map) {
          throw const FormatException('Invalid category change');
        }
        final node = _readNode(change['node'], change['revision']);
        nodes[node.id] = node;
      }
      if (!more) return nodes.values.toList(growable: false);
      after = next;
    }
  }

  Future<void> commit(String decision, Map<String, Object?> body) async {
    if (!_id(decision)) {
      throw const FormatException('Invalid category decision ID');
    }
    final result = await _request(
      'PUT',
      Uri(path: '/v1/category-tree-decisions/$decision'),
      body,
    );
    final node = _readNode(result['node'], result['revision']);
    if (result['decision_id'] != decision ||
        result['action'] != body['action'] ||
        node.revision != decision ||
        node.id != body['node_id'] ||
        node.archived != (body['action'] == 'archive')) {
      throw const FormatException('Invalid category acknowledgement');
    }
  }

  static bool _id(Object? value) =>
      value is String && ledgerUuid.hasMatch(value);

  static CategoryNode _readNode(Object? value, Object? revision) {
    if (value is! Map ||
        !_id(value['id']) ||
        !_id(revision) ||
        (value['parent_id'] != null && !_id(value['parent_id'])) ||
        value['label'] is! String ||
        (value['label'] as String).isEmpty ||
        !categories.containsKey(value['legacy_category_id']) ||
        value['archived'] is! bool) {
      throw const FormatException('Invalid category node');
    }
    return (
      id: value['id'] as String,
      parent: value['parent_id'] as String?,
      label: value['label'] as String,
      fallback: value['legacy_category_id'] as String,
      archived: value['archived'] as bool,
      revision: revision as String,
    );
  }

  Future<Map> _request(
    String method,
    Uri path, [
    Map<String, Object?>? body,
  ]) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    Future<Map> exchange() async {
      final request = await client.openUrl(method, endpoint.resolveUri(path));
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      if (body != null) {
        final data = utf8.encode(jsonEncode(body));
        request.headers.contentType = ContentType.json;
        request.contentLength = data.length;
        request.add(data);
      }
      final response = await request.close();
      final bytes = <int>[];
      await for (final part in response) {
        if (bytes.length + part.length > 512 * 1024) {
          throw const FormatException('Category response too large');
        }
        bytes.addAll(part);
      }
      final status = response.statusCode;
      if (status == 401 || status == 404) throw CategoryTreeError(status, null);
      final payload = jsonDecode(utf8.decode(bytes));
      if (status != 200 && !(method == 'PUT' && status == 201)) {
        final code = payload is Map ? payload['error'] : null;
        throw CategoryTreeError(status, code is String ? code : null);
      }
      if (payload is! Map) {
        throw const FormatException('Invalid category response');
      }
      return payload;
    }

    try {
      return await exchange().timeout(const Duration(seconds: 15));
    } finally {
      client.close(force: true);
    }
  }
}
