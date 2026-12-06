import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'category_review_api.dart';
import 'category_tree_api.dart';
import 'ledger.dart';
import 'sync.dart' show AndroidOutbox;

typedef _PendingDecision = ({String id, String payload, int version});
typedef _ReviewContents = ({
  CategoryState? state,
  _PendingDecision? pending,
  Map<String, CategoryNode> nodes,
});

class CategoryReviewPage extends StatefulWidget {
  const CategoryReviewPage({
    super.key,
    required this.expense,
    required this.endpoint,
    required this.token,
    required this.onAccepted,
  });

  final LedgerEntry expense;
  final Uri? endpoint;
  final String token;
  final Future<void> Function() onAccepted;

  @override
  State<CategoryReviewPage> createState() => _CategoryReviewPageState();
}

class _CategoryReviewPageState extends State<CategoryReviewPage> {
  bool _working = false;
  bool _learn = false;
  LedgerCategory? _choice;
  String? _notice;
  late Future<_ReviewContents> _review = _load();

  Map<String, Object> get _transaction => {
    'origin': widget.endpoint!.origin,
    'transactionId': widget.expense.transactionId!,
  };

  CategoryReviewApi _api() {
    final endpoint = widget.endpoint;
    if (endpoint == null) {
      throw const CategoryRequestError(
        'Set the desktop URL and sync token in Sync.',
      );
    }
    return CategoryReviewApi(
      endpoint,
      widget.token,
      debug: kDebugMode,
      categoryAware: true,
    );
  }

  Future<_ReviewContents> _load() async {
    final api = _api();
    final raw = await AndroidOutbox.channel.invokeMethod<String>(
      'categoryPending',
      _transaction,
    );
    if (raw != null) {
      return (
        state: null,
        pending: _decision(raw),
        nodes: const <String, CategoryNode>{},
      );
    }
    final state = await api.load(widget.expense.transactionId!);
    final nodes = state.version == 2
        ? await CategoryTreeApi(
            api.endpoint,
            api.token,
            debug: kDebugMode,
          ).loadForExpenses()
        : <String, CategoryNode>{};
    return (state: state, pending: null, nodes: nodes);
  }

  _PendingDecision _decision(String raw) {
    final payload = jsonDecode(raw) as Map;
    return (
      id: payload['id'] as String,
      payload: payload['payload'] as String,
      version: payload['version'] as int? ?? 1,
    );
  }

  void _reload() {
    final next = _load();
    setState(() {
      _review = next;
      _choice = null;
      _learn = false;
    });
  }

  Future<void> _send({
    Map<String, Object?>? proposed,
    _PendingDecision? pending,
    int version = 1,
  }) async {
    if (_working) return;
    setState(() {
      _working = true;
      _notice = null;
    });
    var saved = pending;
    Future<void> clear(_PendingDecision decision) =>
        AndroidOutbox.channel.invokeMethod<void>('categoryClear', {
          ..._transaction,
          'decisionId': decision.id,
        });
    try {
      final api = _api();
      if (saved == null && proposed != null) {
        final raw = await AndroidOutbox.channel.invokeMethod<String>(
          'categoryStage',
          {
            ..._transaction,
            'payload': jsonEncode(proposed),
            'version': version,
          },
        );
        saved = _decision(raw!);
      }
      if (saved == null) return;
      try {
        await api.send(saved.id, saved.payload, version: saved.version);
      } on CategoryRequestError catch (error) {
        if (!error.reload) rethrow;
        await clear(saved);
        _notice = error.message;
        return;
      }
      await clear(saved);
      _notice = 'Category updated.';
      await widget.onAccepted();
    } on CategoryRequestError catch (error) {
      _notice = error.message;
    } on Exception {
      _notice = saved == null
          ? 'Could not save the category change.'
          : 'Category change saved on this phone. Retry when the desktop is available.';
    } finally {
      if (mounted) {
        setState(() => _working = false);
        _reload();
      }
    }
  }

  void _correct(CategoryState state, LedgerCategory category, {String? rule}) {
    final learn =
        rule == null &&
        _learn &&
        category.node == null &&
        category.fallback != state.categoryId;
    final version = learn || rule != null ? 1 : state.version;
    _send(
      version: version,
      proposed: {
        'transaction_id': widget.expense.transactionId,
        'expected_revision': state.revision,
        'action': 'correct',
        'category_id': category.fallback,
        if (version == 2) 'category_node_id': category.node,
        if (version == 2) 'approved': true else 'learn': learn,
        if (rule != null) 'suggestion_rule_version': rule,
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final expense = widget.expense;
    return PopScope(
      canPop: !_working,
      child: Scaffold(
        appBar: AppBar(title: const Text('Review category')),
        body: FutureBuilder<_ReviewContents>(
          future: _review,
          builder: (context, snapshot) {
            final result = snapshot.data;
            final state = result?.state;
            final pending = result?.pending;
            final nodes = result?.nodes ?? const <String, CategoryNode>{};
            final current = state == null
                ? null
                : (fallback: state.categoryId, node: state.categoryNodeId);
            final canLearn =
                _choice?.node == null && _choice?.fallback != state?.categoryId;
            final waiting = snapshot.connectionState != ConnectionState.done;
            return ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(
                  expense.merchant,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                Text(displayAmount(expense.currency, expense.amountMinor)),
                const SizedBox(height: 12),
                if (_notice case final String notice) Text(notice),
                if (waiting || _working)
                  const Center(child: CircularProgressIndicator())
                else if (snapshot.hasError) ...[
                  Text(switch (snapshot.error) {
                    CategoryRequestError(:final message) => message,
                    _ => 'Could not load category review from the desktop.',
                  }),
                  OutlinedButton(
                    onPressed: _reload,
                    child: const Text('Reload category'),
                  ),
                ] else if (pending != null) ...[
                  const Text('A category decision is saved on this phone.'),
                  FilledButton(
                    onPressed: () => _send(pending: pending),
                    child: const Text('Retry category change'),
                  ),
                ] else if (state != null) ...[
                  Text(
                    'Current category · ${expenseCategoryLabel(current!, nodes)}',
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<LedgerCategory>(
                    key: ValueKey((state.categoryId, state.revision)),
                    initialValue: _choice,
                    decoration: const InputDecoration(
                      labelText: 'Choose a category',
                    ),
                    items: [
                      for (final category in expenseCategoryChoices(nodes))
                        DropdownMenuItem(
                          value: category,
                          child: Text(
                            expenseCategoryLabel(category, nodes),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    isExpanded: true,
                    onChanged: (value) => setState(() {
                      _choice = value;
                      if (value?.node != null ||
                          value?.fallback == state.categoryId) {
                        _learn = false;
                      }
                    }),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Suggest this category for this merchant',
                    ),
                    value: _learn,
                    onChanged: canLearn
                        ? (value) => setState(() => _learn = value)
                        : null,
                  ),
                  FilledButton(
                    onPressed: _choice == null || _choice == current
                        ? null
                        : () => _correct(state, _choice!),
                    child: const Text('Apply category'),
                  ),
                  if (state.suggestion case final suggestion?
                      when suggestion.categoryId != state.categoryId)
                    OutlinedButton(
                      onPressed: () => _correct(state, (
                        fallback: suggestion.categoryId,
                        node: null,
                      ), rule: suggestion.ruleVersion),
                      child: Text(
                        'Apply suggestion · ${categoryLabel(suggestion.categoryId)}',
                      ),
                    ),
                  if (state.undoId case final String undo)
                    TextButton(
                      onPressed: () => _send(
                        version: state.version,
                        proposed: {
                          'transaction_id': expense.transactionId,
                          'expected_revision': state.revision,
                          'action': 'undo',
                          'undo_decision_id': undo,
                          if (state.version == 2) 'approved': true,
                        },
                      ),
                      child: const Text('Undo last correction'),
                    ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}
