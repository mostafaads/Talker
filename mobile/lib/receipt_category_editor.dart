import 'dart:async';

import 'package:flutter/material.dart';

import 'category_tree_api.dart';
import 'ledger.dart';
import 'receipt_analysis_api.dart';

typedef ReceiptCategoryEdit = ({
  ReceiptCategorySelection? category,
  bool learningChanged,
});

class ReceiptCategoryEditor extends StatefulWidget {
  const ReceiptCategoryEditor({
    super.key,
    required this.title,
    required this.currentCategory,
    required this.api,
    required this.identity,
    required this.newDecision,
    this.nodes = const {},
    this.refreshNodes,
  });

  final String title;
  final ReceiptCategorySelection? currentCategory;
  final ReceiptAnalysisApi api;
  final ReceiptCategoryIdentity? identity;
  final Future<String> Function() newDecision;
  final Map<String, CategoryNode> nodes;
  final Future<Map<String, CategoryNode>> Function()? refreshNodes;

  @override
  State<ReceiptCategoryEditor> createState() => _ReceiptCategoryEditorState();
}

class _ReceiptCategoryEditorState extends State<ReceiptCategoryEditor> {
  late Map<String, CategoryNode> _nodes = widget.nodes;
  late ReceiptCategorySelection? _category = widget.currentCategory;
  ReceiptLearningState? _learning;
  ({String id, ReceiptLearningState state, ReceiptCategorySelection? category})?
  _pending;
  bool _checking = false;
  bool _writing = false;
  bool _checkFailed = false;
  String? _error;

  bool get _canIdentify =>
      widget.identity?.barcode != null || widget.identity?.merchant != null;

  @override
  void initState() {
    super.initState();
    if (_canIdentify) unawaited(_load());
    unawaited(_refreshNodes());
  }

  Future<void> _refreshNodes() async {
    if (widget.refreshNodes case final load?) {
      final nodes = await load();
      if (mounted) setState(() => _nodes = nodes);
    }
  }

  Future<void> _load() async {
    setState(() {
      _checking = true;
      _checkFailed = false;
      _learning = null;
    });
    try {
      final state = await widget.api.readLearning(widget.identity!);
      if (mounted) setState(() => _learning = state);
    } on Exception {
      if (mounted) setState(() => _checkFailed = true);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _write(ReceiptCategorySelection? category) async {
    final state = _learning;
    if (_writing || state == null) return;
    setState(() {
      _writing = true;
      _error = null;
    });
    try {
      final decision = _pending ??= (
        id: await widget.newDecision(),
        state: state,
        category: category,
      );
      await widget.api.applyLearning(
        decision: decision.id,
        state: decision.state,
        category: decision.category?.fallback,
        node: decision.category?.node,
      );
      if (!mounted) return;
      Navigator.of(context).pop<ReceiptCategoryEdit>((
        category: decision.category,
        learningChanged: true,
      ));
    } on Exception catch (error) {
      if (!mounted) return;
      final status = error is ReceiptAnalysisException ? error.status : null;
      final rejected = status != null && status >= 400 && status < 500;
      setState(() {
        if (rejected) _pending = null;
        _error = error is ReceiptAnalysisException
            ? error.message
            : 'Could not confirm the category change. You can try again.';
      });
      if (status == 409 || status == 404) {
        await _refreshNodes();
        if (mounted) await _load();
      }
    } finally {
      if (mounted) setState(() => _writing = false);
    }
  }

  String _label(ReceiptCategorySelection category) {
    final node = _nodes[category.node];
    return node != null && !node.archived && node.fallback == category.fallback
        ? categoryNodePath(node, _nodes)
        : categoryLabel(category.fallback);
  }

  @override
  Widget build(BuildContext context) {
    final custom = _nodes.values.where((node) => !node.archived).toList()
      ..sort(
        (a, b) =>
            categoryNodePath(a, _nodes).compareTo(categoryNodePath(b, _nodes)),
      );
    final choices = <ReceiptCategorySelection>[
      for (final fallback in categories.keys) (fallback: fallback, node: null),
      for (final node in custom) (fallback: node.fallback, node: node.id),
    ];
    final selected = choices.contains(_category)
        ? _category
        : _category == null
        ? null
        : (fallback: _category!.fallback, node: null);
    final canApply = selected != null && !_writing && _pending == null;
    final canWrite = !_writing && !_checking && _pending == null;
    return PopScope(
      canPop: !_writing,
      child: AlertDialog(
        title: Text(widget.title),
        scrollable: true,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButton<ReceiptCategorySelection>(
              value: selected,
              hint: const Text('Category'),
              isExpanded: true,
              items: [
                for (final choice in choices)
                  DropdownMenuItem(
                    value: choice,
                    child: Text(
                      _label(choice),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: _writing || _pending != null
                  ? null
                  : (value) => setState(() => _category = value),
            ),
            const SizedBox(height: 12),
            if (_checking) const Text('Checking saved category…'),
            if (!_canIdentify)
              const Text(
                'Remembering needs a barcode or an approved merchant and item name.',
              ),
            if (_checkFailed)
              TextButton(
                onPressed: _writing ? null : _load,
                child: const Text('Retry desktop check'),
              ),
            if (_learning?.category case final saved?)
              Text(
                'Remembered for future receipts · ${_label((fallback: saved, node: _learning?.node))}',
              ),
            if (selected?.node != null && _learning?.version == 1)
              const Text('This desktop can remember built-in categories.'),
            if (_learning != null && _pending == null)
              TextButton(
                onPressed:
                    canApply &&
                        canWrite &&
                        (selected.node == null || _learning?.version == 2)
                    ? () => _write(selected)
                    : null,
                child: const Text('Remember for future receipts'),
              ),
            if (_learning?.rule != null && _pending == null)
              TextButton(
                onPressed: canWrite ? () => _write(null) : null,
                child: const Text('Undo remembered category'),
              ),
            if (_error case final message?) Text(message),
            if (_pending case final decision?)
              TextButton(
                onPressed: _writing ? null : () => _write(decision.category),
                child: const Text('Retry desktop change'),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _writing ? null : () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: canApply
                ? () => Navigator.pop<ReceiptCategoryEdit>(context, (
                    category: selected,
                    learningChanged: false,
                  ))
                : null,
            child: const Text('Apply to this draft'),
          ),
        ],
      ),
    );
  }
}
