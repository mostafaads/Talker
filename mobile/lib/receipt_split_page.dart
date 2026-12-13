import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'category_tree_api.dart';
import 'ledger.dart';
import 'receipt_split_api.dart';
import 'sync.dart' show AndroidOutbox, parseDecimalAmount;

typedef _PendingSplit = ({String id, String payload, int version});

class ReceiptSplitPage extends StatefulWidget {
  const ReceiptSplitPage({
    super.key,
    required this.expense,
    required this.endpoint,
    required this.token,
    this.resolveEvidence,
  });

  final LedgerEntry expense;
  final Uri endpoint;
  final String token;
  final Future<String> Function()? resolveEvidence;

  @override
  State<ReceiptSplitPage> createState() => _ReceiptSplitPageState();
}

class _SplitInput {
  LedgerCategory? category;
  final amount = TextEditingController();
}

class _ReceiptSplitPageState extends State<ReceiptSplitPage> {
  final _inputs = [_SplitInput(), _SplitInput()];
  final _channel = AndroidOutbox.channel;
  late final _api = ReceiptSplitApi(
    widget.endpoint,
    widget.token,
    debug: kDebugMode,
  );
  ReceiptSplit? _saved;
  _PendingSplit? _pending;
  int? _version;
  Map<String, CategoryNode> _nodes = const {};
  List<LedgerCategory> _choices = expenseCategoryChoices(const {});
  bool _treeUnavailable = false;
  int _treeRefresh = 0;
  bool _busy = false;
  String? _error;

  Map<String, Object?> get _key => {
    'origin': widget.endpoint.origin,
    'transactionId': widget.expense.transactionId,
    'receiptSplit': true,
  };

  bool get _decimal =>
      const {'EGP', 'USD', 'EUR'}.contains(widget.expense.currency);
  int? _parse(String input) => _decimal
      ? parseDecimalAmount(input.trim(), maxWholeDigits: 10)
      : int.tryParse(input.trim());

  int get _allocated =>
      _inputs.fold(0, (sum, input) => sum + (_parse(input.amount.text) ?? 0));

  List<ReceiptAllocation>? get _allocations {
    final parsed = <ReceiptAllocation>[];
    final chosen = <LedgerCategory>{};
    for (final input in _inputs) {
      final category = input.category;
      final amount = _parse(input.amount.text);
      if (category == null ||
          !_choices.contains(category) ||
          amount == null ||
          amount <= 0 ||
          !chosen.add(category)) {
        return null;
      }
      parsed.add((
        category: category.fallback,
        node: category.node,
        subcategory: null,
        minor: amount,
      ));
    }
    return _allocated == widget.expense.amountMinor ? parsed : null;
  }

  @override
  void initState() {
    super.initState();
    _run(_load);
  }

  @override
  void dispose() {
    for (final input in _inputs) {
      input.amount.dispose();
    }
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      _error = error is ReceiptSplitError
          ? error.message
          : 'Could not complete the split. Check the desktop connection and try again.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  _PendingSplit _decode(String value) {
    final data = jsonDecode(value) as Map;
    return (
      id: data['id'] as String,
      payload: data['payload'] as String,
      version: data['version'] as int? ?? 1,
    );
  }

  Future<void> _clear(_PendingSplit pending) async {
    await _channel.invokeMethod<void>('categoryClear', {
      ..._key,
      'decisionId': pending.id,
    });
    _pending = null;
  }

  Future<void> _load() async {
    final raw = await _channel.invokeMethod<String>('categoryPending', _key);
    _pending = raw == null ? null : _decode(raw);
    final result = await _api.lookup(widget.expense);
    _saved = result.split;
    _version = result.version;
    final pending = _pending;
    if (_saved != null && pending != null) await _clear(pending);
    await _refreshCategories();
  }

  Future<void> _refreshCategories() async {
    var available = <String, CategoryNode>{};
    _treeUnavailable = false;
    if (_version == 2) {
      try {
        final nodes = await CategoryTreeApi(
          widget.endpoint,
          widget.token,
          debug: kDebugMode,
        ).load();
        available = {for (final node in nodes) node.id: node};
      } on Exception {
        _treeUnavailable = true;
      }
    }
    _choices = expenseCategoryChoices(available);
    _nodes = _treeUnavailable && _saved != null
        ? await CategoryTreeApi.readExpenseCache(widget.endpoint)
        : available;
    for (final input in _inputs) {
      if (!_choices.contains(input.category)) input.category = null;
    }
    _treeRefresh++;
  }

  Future<void> _approve(List<ReceiptAllocation> allocations) async {
    final version = _version!;
    final evidence = await widget.resolveEvidence!();
    final raw = await _channel.invokeMethod<String>('categoryStage', {
      ..._key,
      'version': version,
      'payload': jsonEncode({
        'approved': true,
        'transaction_id': widget.expense.transactionId,
        'evidence_id': evidence,
        'currency': widget.expense.currency,
        'allocations': allocations
            .map(
              (allocation) =>
                  receiptAllocationJson(allocation, version: version),
            )
            .toList(),
      }),
    });
    _pending = _decode(raw!);
    await _sendPending();
  }

  Future<void> _sendPending() async {
    final pending = _pending!;
    try {
      _saved = await _api.approve(
        widget.expense,
        pending.id,
        pending.payload,
        version: pending.version,
      );
    } on ReceiptSplitError catch (error) {
      if (error.categoryChanged) {
        await _clear(pending);
        await _refreshCategories();
        rethrow;
      }
      if (error.conflict) await _load();
      if (_saved == null) rethrow;
    }
    if (_pending != null) await _clear(pending);
    if (pending.version == 2 && (_version != 2 || _treeUnavailable)) {
      _version = 2;
      await _refreshCategories();
    }
  }

  String _amount(int minor) => displayAmount(widget.expense.currency, minor);

  String? _allocationNote(ReceiptAllocation allocation) {
    if (allocation.subcategory case final subcategory?) {
      return subcategory.replaceAll('_', ' ');
    }
    if (allocation.node == null) return null;
    final node = _nodes[allocation.node];
    if (node == null || node.fallback != allocation.category) {
      return 'Custom category label unavailable';
    }
    return node.archived ? 'Archived category' : null;
  }

  @override
  Widget build(BuildContext context) {
    final saved = _saved;
    final allocations = _allocations;
    return Scaffold(
      appBar: AppBar(title: const Text('Receipt split')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(widget.expense.merchant),
          Text('Confirmed expense · ${_amount(widget.expense.amountMinor)}'),
          if (_error case final error?)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(error),
            ),
          if (_busy) const LinearProgressIndicator(),
          if (saved != null) ...[
            const ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('Approved split'),
            ),
            for (final allocation in saved.allocations)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  expenseCategoryLabel((
                    fallback: allocation.category,
                    node: allocation.node,
                  ), _nodes),
                ),
                subtitle: switch (_allocationNote(allocation)) {
                  final note? => Text(note),
                  null => null,
                },
                trailing: Text(_amount(allocation.minor)),
              ),
          ] else if (_pending != null) ...[
            const Text(
              'Approval saved on this phone. Retry it to confirm the desktop result.',
            ),
            FilledButton(
              onPressed: _busy ? null : () => _run(_sendPending),
              child: const Text('Retry split approval'),
            ),
          ] else if (_version != null && widget.resolveEvidence != null) ...[
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'Assign the full expense to at least two categories.',
              ),
            ),
            if (_treeUnavailable)
              const Text(
                'Custom categories are unavailable. Built-in categories are still available.',
              ),
            for (final (index, input) in _inputs.indexed) ...[
              DropdownButtonFormField<LedgerCategory>(
                key: ValueKey((input, _treeRefresh)),
                initialValue: input.category,
                decoration: InputDecoration(labelText: 'Category ${index + 1}'),
                isExpanded: true,
                items: [
                  for (final category in _choices)
                    DropdownMenuItem(
                      value: category,
                      child: Text(
                        expenseCategoryLabel(category, _nodes),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: _busy
                    ? null
                    : (value) => setState(() => input.category = value),
              ),
              TextField(
                controller: input.amount,
                enabled: !_busy,
                decoration: InputDecoration(
                  labelText:
                      'Amount ${index + 1}${_decimal ? '' : ' (minor units)'}',
                ),
                keyboardType: TextInputType.numberWithOptions(
                  decimal: _decimal,
                ),
                onChanged: (_) => setState(() {}),
              ),
              if (index >= 2)
                TextButton(
                  onPressed: _busy
                      ? null
                      : () {
                          setState(() => _inputs.remove(input));
                          WidgetsBinding.instance.addPostFrameCallback(
                            (_) => input.amount.dispose(),
                          );
                        },
                  child: Text('Remove allocation ${index + 1}'),
                ),
              const SizedBox(height: 12),
            ],
            if (_inputs.length < _choices.length && _inputs.length < 100)
              TextButton(
                onPressed: _busy
                    ? null
                    : () => setState(() => _inputs.add(_SplitInput())),
                child: const Text('Add category'),
              ),
            Text(
              'Unallocated · ${_amount(widget.expense.amountMinor - _allocated)}',
            ),
            FilledButton(
              onPressed: _busy || allocations == null
                  ? null
                  : () => _run(() => _approve(allocations)),
              child: const Text('Approve split'),
            ),
          ] else if (_version != null)
            const Text(
              'No approved split. Open the linked receipt to assign categories.',
            )
          else if (!_busy)
            OutlinedButton(
              onPressed: () => _run(_load),
              child: const Text('Retry lookup'),
            ),
        ],
      ),
    );
  }
}
