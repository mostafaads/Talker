import 'dart:async';

import 'package:flutter/material.dart';

import 'ledger.dart';
import 'receipt_analysis_api.dart';

typedef ReceiptCategoryEdit = ({String? category, bool learningChanged});

class ReceiptCategoryEditor extends StatefulWidget {
  const ReceiptCategoryEditor({
    super.key,
    required this.title,
    required this.currentCategory,
    required this.api,
    required this.identity,
    required this.newDecision,
  });

  final String title;
  final String? currentCategory;
  final ReceiptAnalysisApi api;
  final ReceiptCategoryIdentity? identity;
  final Future<String> Function() newDecision;

  @override
  State<ReceiptCategoryEditor> createState() => _ReceiptCategoryEditorState();
}

class _ReceiptCategoryEditorState extends State<ReceiptCategoryEditor> {
  late String? _category = categories.containsKey(widget.currentCategory)
      ? widget.currentCategory
      : null;
  ReceiptLearningState? _learning;
  ({String id, ReceiptLearningState state, String? category})? _pending;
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

  Future<void> _write(String? category) async {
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
        category: decision.category,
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
      if (status == 409 || status == 404) await _load();
    } finally {
      if (mounted) setState(() => _writing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final canApply = _category != null && !_writing && _pending == null;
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
            DropdownButtonFormField<String>(
              initialValue: _category,
              decoration: const InputDecoration(labelText: 'Category'),
              isExpanded: true,
              items: [
                for (final entry in categories.entries)
                  DropdownMenuItem(value: entry.key, child: Text(entry.value)),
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
              Text('Remembered for future receipts · ${categoryLabel(saved)}'),
            if (_learning != null && _pending == null)
              TextButton(
                onPressed: canApply && canWrite
                    ? () => _write(_category)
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
                    category: _category,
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
