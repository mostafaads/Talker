import 'dart:async';

import 'package:flutter/material.dart';

import 'category_tree_api.dart';
import 'ledger.dart';

class CategoryTreePage extends StatefulWidget {
  const CategoryTreePage({super.key, required this.api, required this.newId});

  final CategoryTreeApi api;
  final Future<String> Function() newId;

  @override
  State<CategoryTreePage> createState() => _CategoryTreePageState();
}

class _CategoryTreePageState extends State<CategoryTreePage> {
  Map<String, CategoryNode> _nodes = {};
  ({String id, Map<String, Object?> body})? _pending;
  bool _busy = false;
  bool _ready = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _ready = false;
      _message = null;
    });
    try {
      final nodes = await widget.api.load();
      if (!mounted) return;
      setState(() {
        _nodes = {for (final node in nodes) node.id: node};
        _ready = true;
      });
    } on Exception catch (error) {
      if (mounted) setState(() => _message = _description(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _description(Object error) => error is CategoryTreeError
      ? error.message
      : 'Could not reach the desktop or read its category response.';

  Future<void> _save([Map<String, Object?>? body]) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    String? rejection;
    var refresh = false;
    try {
      if (_pending == null) {
        final request = body!;
        final id = await widget.newId();
        if (request['action'] == 'create') {
          request['node_id'] = await widget.newId();
        }
        _pending = (id: id, body: request);
      }
      await widget.api.commit(_pending!.id, _pending!.body);
      _pending = null;
      refresh = true;
    } on Exception catch (error) {
      if (error is CategoryTreeError &&
          error.status >= 400 &&
          error.status < 500) {
        _pending = null;
        refresh = error.status == 409 || error.status == 404;
      }
      rejection = _description(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    if (refresh) await _refresh();
    if (mounted && rejection != null) setState(() => _message = rejection);
  }

  String _path(CategoryNode node) {
    final path = [node.label];
    var parent = node.parent;
    while (parent != null && path.length < 8) {
      final ancestor = _nodes[parent];
      if (ancestor == null) break;
      path.insert(0, ancestor.label);
      parent = ancestor.parent;
    }
    return path.join(' / ');
  }

  Future<void> _edit(
    String action, {
    CategoryNode? node,
    CategoryNode? parent,
  }) async {
    final title = switch (action) {
      'rename' => 'Rename category',
      'archive' => 'Archive category',
      _ => parent == null ? 'Create category' : 'Create subcategory',
    };
    var label = node?.label ?? '';
    String? fallback;
    final approve = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(title),
          scrollable: true,
          content: action == 'archive'
              ? Text(
                      'Archive ${_path(node!)}? It will stay in the archived list.',
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (parent != null) Text(_path(parent)),
                    TextFormField(
                      initialValue: label,
                      autofocus: true,
                      maxLength: 80,
                      decoration: const InputDecoration(labelText: 'Name'),
                      onChanged: (value) => update(() => label = value),
                    ),
                    if (action == 'create' && parent == null)
                      DropdownButtonFormField<String>(
                        initialValue: fallback,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Category used in older versions',
                        ),
                        items: [
                          for (final entry in categories.entries)
                            DropdownMenuItem(
                              value: entry.key,
                              child: Text(entry.value),
                            ),
                        ],
                        onChanged: (value) => update(() => fallback = value),
                      ),
                  ],
                ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed:
                  action == 'archive' ||
                      (label.trim().isNotEmpty &&
                          !label.contains(RegExp(r'[/\\\x00-\x1f]')) &&
                          (action != 'create' ||
                              parent != null ||
                              fallback != null))
                  ? () => Navigator.pop(dialog, true)
                  : null,
              child: Text(title),
            ),
          ],
        ),
      ),
    );
    if (!mounted || approve != true) return;
    await _save({
      'approved': true,
      'action': action,
      'expected_revision': node?.revision,
      if (node != null) 'node_id': node.id,
      if (action != 'archive') 'label': label.trim(),
      if (action == 'create') 'parent_id': parent?.id,
      if (action == 'create' && parent == null) 'legacy_category_id': fallback,
    });
  }

  @override
  Widget build(BuildContext context) {
    final canChange = _ready && !_busy && _pending == null;
    final nodes = _nodes.values.toList()
      ..sort(
        (a, b) => _path(a).toLowerCase().compareTo(_path(b).toLowerCase()),
      );
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Manage categories'),
          actions: [
            IconButton(
              tooltip: 'Refresh categories',
              onPressed: _busy || _pending != null ? null : _refresh,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (_busy) const LinearProgressIndicator(),
            if (_message case final message?)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(message, semanticsLabel: message),
              ),
            if (_pending != null)
              OutlinedButton(
                onPressed: _busy ? null : () => _save(),
                child: const Text('Retry approved change'),
              ),
            if (_ready) ...[
              FilledButton.icon(
                onPressed: canChange ? () => _edit('create') : null,
                icon: const Icon(Icons.add),
                label: const Text('New category'),
              ),
              if (nodes.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('No custom categories yet.'),
                ),
              for (final node in nodes)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(_path(node)),
                  subtitle: Text(
                    node.archived ? 'Archived' : categoryLabel(node.fallback),
                  ),
                  trailing: node.archived
                      ? null
                      : PopupMenuButton<String>(
                          tooltip: 'Actions for ${node.label}',
                          enabled: canChange,
                          onSelected: (action) => action == 'create'
                              ? _edit(action, parent: node)
                              : _edit(action, node: node),
                          itemBuilder: (_) => const [
                            PopupMenuItem(
                              value: 'create',
                              child: Text('Add subcategory'),
                            ),
                            PopupMenuItem(
                              value: 'rename',
                              child: Text('Rename'),
                            ),
                            PopupMenuItem(
                              value: 'archive',
                              child: Text('Archive'),
                            ),
                          ],
                        ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
