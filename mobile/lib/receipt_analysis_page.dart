import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'category_tree_api.dart';
import 'ledger.dart';
import 'receipt_analysis_api.dart';
import 'receipt_category_editor.dart';
import 'sync.dart' show AndroidOutbox;

typedef ReceiptAnalysisPhoto = ({String id, String view});

class ReceiptAnalysisPage extends StatefulWidget {
  const ReceiptAnalysisPage({
    super.key,
    required this.channel,
    required this.session,
    required this.source,
    required this.photos,
    required this.endpoint,
    required this.token,
  });

  final MethodChannel channel;
  final String session;
  final String source;
  final List<ReceiptAnalysisPhoto> photos;
  final Uri? endpoint;
  final String token;

  @override
  State<ReceiptAnalysisPage> createState() => _ReceiptAnalysisPageState();
}

class _ReceiptAnalysisPageState extends State<ReceiptAnalysisPage> {
  late final _fields = [for (final _ in widget.photos) TextEditingController()];
  bool _reading = true;
  bool _sending = false;
  String? _message;
  ReceiptAnalysisDraft? _draft;
  String? _approvedMerchant;
  final _categoryHints = <ReceiptCategoryIdentity, ReceiptCategoryHint>{};
  final _learningVersions = <ReceiptCategoryIdentity, int>{};
  final _draftCategories = <int, ReceiptCategorySelection>{};
  Map<String, CategoryNode> _nodes = const {};
  Future<Map<String, CategoryNode>>? _treeLoad;
  late final _api = ReceiptAnalysisApi(
    widget.endpoint!,
    widget.token,
    debug: kDebugMode,
    categoryAware: true,
  );

  Map<String, Object?> get _retryKey => {
    'session': widget.session,
    'origin': widget.endpoint!.origin,
  };

  String get _selection => jsonEncode([
    widget.source,
    for (final photo in widget.photos) [photo.id, photo.view],
  ]);

  @override
  void initState() {
    super.initState();
    unawaited(_prepare());
  }

  Future<void> _prepare() async {
    if (widget.endpoint != null && await _restoreRetry()) return;
    if (!mounted) return;
    var unreadable = false;
    for (final (index, photo) in widget.photos.indexed) {
      try {
        final text = await widget.channel.invokeMethod<String>(
          'readReceiptText',
          {'id': photo.id, 'language': 'mixed'},
        );
        if (!mounted) return;
        _fields[index].text = redactReceiptText(text ?? '');
        unreadable |= _fields[index].text.isEmpty;
      } on PlatformException {
        unreadable = true;
      }
    }
    if (!mounted) return;
    setState(() {
      _reading = false;
      if (unreadable) {
        _message =
            'Some photos had no readable text. Enter the text or go back and exclude the photo.';
      }
    });
  }

  Future<bool> _restoreRetry() async {
    try {
      final saved = await widget.channel.invokeMethod<String>(
        'readAnalysisRetry',
        _retryKey,
      );
      if (!mounted || saved == null) return false;
      final record = jsonDecode(saved);
      if (record is! Map || record['selection'] != _selection) return false;
      final texts = record['texts'];
      if (texts is! List ||
          texts.length != _fields.length ||
          !texts.every(
            (text) => text is String && redactReceiptText(text) == text,
          )) {
        return false;
      }
      for (final (index, field) in _fields.indexed) {
        field.text = texts[index] as String;
      }
      setState(() {
        _reading = false;
        _message = 'Saved approved text is ready to review and resend.';
      });
      return true;
    } on PlatformException {
      return false;
    } on FormatException {
      return false;
    }
  }

  Future<void> _saveRetry(String payload, {bool clear = false}) =>
      widget.channel.invokeMethod<void>('writeAnalysisRetry', {
        ..._retryKey,
        'payload': payload,
        'clear': clear,
      });

  @override
  void dispose() {
    for (final field in _fields) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _approve() async {
    final endpoint = widget.endpoint;
    if (_reading || _sending || endpoint == null) return;
    var changed = false;
    for (final field in _fields) {
      final clean = redactReceiptText(field.text);
      if (clean != field.text) {
        field.text = clean;
        changed = true;
      }
    }
    if (changed) {
      setState(
        () => _message =
            'More sensitive text was removed. Check this version before sending.',
      );
      return;
    }
    setState(() {
      _sending = true;
      _message = null;
    });
    try {
      final api = _api;
      final segments = [
        for (final (index, photo) in widget.photos.indexed)
          (id: photo.id, view: photo.view, text: _fields[index].text),
      ];
      final saved = jsonEncode({
        'selection': _selection,
        'texts': [for (final segment in segments) segment.text],
      });
      final draft = await api.analyze(
        session: widget.session,
        source: widget.source,
        segments: segments,
        beforeSend: () => _saveRetry(saved),
      );
      if (mounted) {
        setState(() {
          _draft = draft;
          _approvedMerchant = approvedReceiptMerchant(segments);
        });
      }
      unawaited(_suggestCategories(api, draft));
      if (mounted) unawaited(_refreshTree());
      await _saveRetry(saved, clear: true);
    } on PlatformException {
      if (mounted) {
        setState(
          () => _message = _draft == null
              ? 'Could not save approved text on this phone. Try again.'
              : 'The draft arrived, but the saved retry could not be cleared.',
        );
      }
    } on Exception catch (error) {
      if (!mounted) return;
      setState(() {
        _message = error is ReceiptAnalysisException
            ? error.message
            : error is FormatException
            ? 'The desktop returned an invalid receipt draft.'
            : 'Could not reach the desktop. Your text is still here to retry.';
      });
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<Map<String, CategoryNode>> _refreshTree() =>
      _treeLoad ??= _readTree().whenComplete(() => _treeLoad = null);

  Future<Map<String, CategoryNode>> _readTree() async {
    var nodes = <String, CategoryNode>{};
    try {
      final tree = await CategoryTreeApi(
        widget.endpoint!,
        widget.token,
        debug: kDebugMode,
      ).load();
      nodes = {for (final node in tree) node.id: node};
    } on Exception {
      // The draft can still show and edit built-in categories.
    }
    if (mounted) setState(() => _nodes = nodes);
    return nodes;
  }

  String _categoryLabel(ReceiptCategorySelection selection) {
    final node = _nodes[selection.node];
    return node != null && !node.archived && node.fallback == selection.fallback
        ? categoryNodePath(node, _nodes)
        : categoryLabel(selection.fallback);
  }

  Future<void> _suggestCategories(
    ReceiptAnalysisApi api,
    ReceiptAnalysisDraft draft,
  ) async {
    final items =
        draft.items
            .where(
              (item) =>
                  _approvedMerchant != null ||
                  item.barcode != null ||
                  item.category == null ||
                  item.category == uncategorized,
            )
            .toList()
          ..sort((a, b) => (b.amount ?? -1).compareTo(a.amount ?? -1));
    for (final item in items) {
      if (!mounted) return;
      final identity = receiptCategoryIdentity(
        item,
        merchant: _approvedMerchant,
      );
      if (identity == null ||
          _categoryHints.containsKey(identity) ||
          _learningVersions.containsKey(identity)) {
        continue;
      }
      try {
        final hint = await api.suggestCategory(identity, draft.currency);
        if (!mounted || hint == null) return;
        if (!_learningVersions.containsKey(identity)) {
          setState(() => _categoryHints[identity] = hint);
        }
      } on FormatException {
        continue;
      } on Exception {
        return;
      }
    }
  }

  Future<void> _editCategory(int index, ReceiptAnalysisItem item) async {
    final api = _api;
    final identity = receiptCategoryIdentity(item, merchant: _approvedMerchant);
    final hint = _categoryHints[identity];
    final fallback = hint?.category ?? item.category;
    final result = await showDialog<ReceiptCategoryEdit>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ReceiptCategoryEditor(
        title: _itemTitle(item),
        currentCategory:
            _draftCategories[index] ??
            (fallback != null && categories.containsKey(fallback)
                ? (fallback: fallback, node: hint?.node)
                : null),
        api: api,
        identity: identity,
        nodes: _nodes,
        refreshNodes: _refreshTree,
        newDecision: () async =>
            (await AndroidOutbox.channel.invokeMethod<String>('bankId'))!,
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      if (result.category case final category?) {
        _draftCategories[index] = category;
      }
      if (result.learningChanged && identity != null) {
        _learningVersions.update(
          identity,
          (version) => version + 1,
          ifAbsent: () => 1,
        );
        _categoryHints.remove(identity);
      }
    });
    if (!result.learningChanged || identity == null) return;
    final version = _learningVersions[identity];
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result.category == null
              ? 'Remembered category undone'
              : 'Category remembered for future receipts',
        ),
      ),
    );
    try {
      final hint = await api.suggestCategory(identity, _draft!.currency);
      if (mounted && hint != null && _learningVersions[identity] == version) {
        setState(() => _categoryHints[identity] = hint);
      }
    } on Exception {
      // The draft is still editable when the optional advice cannot be refreshed.
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(_draft == null ? 'Review receipt text' : 'Receipt draft'),
    ),
    body: _reading
        ? const Center(
            child: CircularProgressIndicator(
              semanticsLabel: 'Reading photos on this phone',
            ),
          )
        : ListView(
            padding: const EdgeInsets.all(20),
            children: [
              if (_draft case final draft?) ...[
                ..._draftItems(draft),
                if (_message case final message?) Text(message),
              ] else ...[
                const Text(
                  'Check the text for personal details before sharing. Your photos stay on your phone.',
                ),
                const SizedBox(height: 16),
                for (final (index, field) in _fields.indexed) ...[
                  TextField(
                    controller: field,
                    readOnly: _sending,
                    minLines: 3,
                    maxLines: 8,
                    decoration: InputDecoration(
                      labelText:
                          'Photo ${index + 1} · ${_viewLabel(widget.photos[index].view)}',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                if (_message case final message?) Text(message),
                if (widget.endpoint == null)
                  const Text(
                    'Set up your desktop connection in Sync before sending.',
                  ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _sending || widget.endpoint == null
                      ? null
                      : _approve,
                  icon: const Icon(Icons.send_outlined),
                  label: Text(
                    _sending ? 'Analyzing…' : 'Approve and send text',
                  ),
                ),
              ],
            ],
          ),
  );

  static String _viewLabel(String? view) => switch (view) {
    'wide' => 'Wide view',
    'close' => 'Close-up',
    _ => 'Automatic view',
  };

  static String _itemTitle(ReceiptAnalysisItem item) =>
      item.description.isEmpty ? 'Unreadable item' : item.description;

  String _categoryDetail(int index, ReceiptAnalysisItem item) {
    if (_draftCategories[index] case final local?) {
      return 'This draft · ${_categoryLabel(local)}';
    }
    final hint =
        _categoryHints[receiptCategoryIdentity(
          item,
          merchant: _approvedMerchant,
        )];
    if (hint?.category case final suggested?) {
      return [
        'Suggested ${_categoryLabel((fallback: suggested, node: hint?.node))}',
        if (hint?.node == null &&
            suggested == item.category &&
            item.subcategory != null)
          item.subcategory!.replaceAll('_', ' '),
      ].join(' · ');
    }
    return switch (hint?.status) {
      'product_ambiguous' => 'Multiple matches · category needs review',
      'category_gap' when hint?.label != null =>
        'Possible new category · ${hint!.label}',
      'category_gap' => 'No matching category · needs review',
      _ when item.category == null || item.category == uncategorized =>
        'Category needs review',
      _ => [
        categoryLabel(item.category!),
        if (item.subcategory case final subcategory?)
          subcategory.replaceAll('_', ' '),
      ].join(' · '),
    };
  }

  List<Widget> _draftItems(ReceiptAnalysisDraft draft) {
    final currency = draft.currency;
    final total = draft.total;
    final remainder = draft.remainder;
    return [
      Text(
        total != null && currency != null
            ? 'Receipt total · ${displayAmount(currency, total)}'
            : 'Receipt total or currency needs review',
      ),
      for (final (index, item) in draft.items.indexed)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(_itemTitle(item)),
          subtitle: Text(
            [
              _categoryDetail(index, item),
              if (currency != null && item.amount != null)
                displayAmount(currency, item.amount!)
              else
                'Amount needs review',
            ].join('\n'),
          ),
          isThreeLine: true,
          trailing: IconButton(
            tooltip: 'Edit category for ${_itemTitle(item)}',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => _editCategory(index, item),
          ),
        ),
      for (final hint in draft.views)
        Text(
          hint.view == null
              ? 'Photo ${hint.photo} · View needs review'
              : 'Photo ${hint.photo} · Suggested ${_viewLabel(hint.view).toLowerCase()}',
        ),
      if (currency != null && remainder != null && remainder != 0)
        Text('Difference to review · ${displayAmount(currency, remainder)}'),
      if (currency != null && draft.corrections.isNotEmpty)
        for (final changes in draft.corrections)
          Text(
            changes
                .map((change) {
                  final verb = change.action == 'add' ? 'Add' : 'Remove';
                  return '$verb ${displayAmount(currency, change.amount)}';
                })
                .join(' · '),
          ),
      if (draft.issues.isNotEmpty) const SizedBox(height: 12),
      for (final issue in draft.issues.toSet())
        Text(switch (issue) {
          'currency_unresolved' => 'The receipt currency is unclear.',
          'missing_segments' => 'Some receipt views may be missing.',
          'alignment_uncertain' ||
          'possible_duplicate' => 'Some receipt rows may overlap or repeat.',
          'gap_or_second_receipt' ||
          'possible_second_receipt' => 'Check for a gap or a second receipt.',
          'rounding_unresolved' => 'Check the receipt rounding.',
          _ => 'Some receipt details need review.',
        }),
    ];
  }
}
