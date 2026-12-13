import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ledger.dart';
import 'receipt_approval_sync.dart';
import 'receipt_split_page.dart';
import 'sync.dart' show parseDecimalAmount;

class ReceiptApprovalPage extends StatefulWidget {
  const ReceiptApprovalPage({
    super.key,
    required this.channel,
    required this.evidenceId,
    required this.endpoint,
    required this.token,
    required this.expenses,
    required this.onSaved,
  });

  final MethodChannel channel;
  final String evidenceId;
  final Uri? endpoint;
  final String token;
  final List<LedgerEntry> expenses;
  final Future<void> Function() onSaved;

  @override
  State<ReceiptApprovalPage> createState() => _ReceiptApprovalPageState();
}

class _ReceiptApprovalPageState extends State<ReceiptApprovalPage> {
  final _merchant = TextEditingController();
  final _total = TextEditingController();
  String? _currency;
  String? _transaction;
  DateTime? _date;
  String? _error;
  bool _saving = false;
  late Future<Map<Object?, Object?>?> _state = _load();

  Map<String, Object> get _key => {
    'id': widget.evidenceId,
    'origin': widget.endpoint!.origin,
  };

  Future<Map<Object?, Object?>?> _load() async => widget.endpoint == null
      ? null
      : widget.channel.invokeMapMethod<Object?, Object?>(
          'approvalDetails',
          _key,
        );

  void _reload() {
    final next = _load();
    setState(() {
      _state = next;
    });
  }

  Future<void> _save() async {
    if (_saving || widget.endpoint == null) return;
    final merchant = _merchant.text.trim();
    if (merchant.isNotEmpty &&
        (!RegExp(r'\p{L}', unicode: true).hasMatch(merchant) ||
            RegExp(
              r'[\[\]\x00-\x1f]|(?:\p{Nd}[ -]?){8,}|\b(?:otp|authorization|password|card|account)\b',
              unicode: true,
              caseSensitive: false,
            ).hasMatch(merchant))) {
      setState(
        () =>
            _error = 'Enter the merchant name only. Leave it blank if unknown.',
      );
      return;
    }
    final entered = _total.text.trim();
    final amount = entered.isEmpty
        ? null
        : parseDecimalAmount(entered, maxWholeDigits: 7, allowZero: true);
    if (entered.isNotEmpty && (amount == null || _currency == null)) {
      setState(
        () => _error =
            'Choose the currency and enter a total with up to two decimal places.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.channel.invokeMethod<void>('approveEvidence', {
        ..._key,
        'merchant': merchant.isEmpty ? null : merchant,
        'date': _date?.toIso8601String().split('T').first,
        'currency': _currency,
        'amount': amount,
        'transactionId': _transaction,
      });
      if (!mounted) return;
      _reload();
      unawaited(widget.onSaved());
    } on PlatformException {
      if (mounted) setState(() => _error = 'Could not save this approval.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickDate() async {
    final today = cairoDay(DateTime.now());
    final picked = await showDatePicker(
      context: context,
      initialDate: _date ?? today,
      firstDate: DateTime(2000),
      lastDate: today,
    );
    if (picked != null && mounted) setState(() => _date = picked);
  }

  @override
  void dispose() {
    _merchant.dispose();
    _total.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final endpoint = widget.endpoint;
    final dates = MaterialLocalizations.of(context);
    final confirmed = <String, LedgerEntry>{
      for (final row in widget.expenses)
        if (row.status == 'confirmed' && row.transactionId != null)
          row.transactionId!: row,
    }.values.toList()..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    return Scaffold(
      appBar: AppBar(title: const Text('Approve receipt')),
      body: FutureBuilder(
        future: _state,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: OutlinedButton(
                onPressed: _reload,
                child: const Text('Reload approval status'),
              ),
            );
          }
          final details = snapshot.data;
          final state = details?['state'];
          if (endpoint == null || state != null) {
            final candidate = details?['candidate'] as String?;
            final saved = candidate == null
                ? null
                : jsonDecode(candidate) as Map;
            final extraction = saved?['candidate']?['extraction'] as Map?;
            final decision = details?['decision'] as String?;
            final link = decision == null ? null : jsonDecode(decision) as Map;
            final expense = confirmed
                .where((row) => row.transactionId == link?['transaction_id'])
                .firstOrNull;
            return ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(switch (state) {
                  'sent' => 'Approved receipt synced.',
                  'blocked' =>
                    'The desktop rejected this approval. The receipt is still saved on this phone.',
                  'queued' =>
                    'Approval saved on this phone. Waiting for desktop sync.',
                  _ =>
                    'Enter an HTTPS desktop URL in Sync to save an approval for that desktop.',
                }),
                if (extraction?['merchant'] case final String merchant)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Merchant'),
                    subtitle: Text(merchant),
                  ),
                if (extraction?['receipt_date'] case final String date)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Receipt date'),
                    subtitle: Text(date),
                  ),
                if (extraction?['currency'] case final String currency)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Receipt total'),
                    subtitle: Text(switch (extraction?['total_minor']) {
                      final int total => displayAmount(currency, total),
                      _ => currency,
                    }),
                  ),
                if (state == 'sent' &&
                    endpoint != null &&
                    expense != null &&
                    candidate != null)
                  OutlinedButton(
                    onPressed: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => ReceiptSplitPage(
                          expense: expense,
                          endpoint: endpoint,
                          token: widget.token,
                          resolveEvidence: () =>
                              ReceiptApprovalSync(
                                widget.channel,
                              ).canonicalEvidence(
                                endpoint,
                                widget.token,
                                candidate,
                              ),
                        ),
                      ),
                    ),
                    child: const Text('Review spending split'),
                  ),
                if (state == 'queued')
                  TextButton(
                    onPressed: _reload,
                    child: const Text('Refresh status'),
                  ),
              ],
            );
          }
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text('Desktop · ${endpoint.authority}'),
              const SizedBox(height: 12),
              const Text(
                'Review the image before approving. Leave unknown fields blank. Approval shares these details with the desktop.',
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _merchant,
                maxLength: 100,
                decoration: const InputDecoration(labelText: 'Merchant'),
              ),
              OutlinedButton(
                onPressed: _saving ? null : _pickDate,
                child: Text(
                  _date == null
                      ? 'Choose receipt date'
                      : dates.formatShortDate(_date!),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _currency ?? '',
                decoration: const InputDecoration(labelText: 'Currency'),
                items: const [
                  DropdownMenuItem(value: '', child: Text('Unknown')),
                  DropdownMenuItem(value: 'EGP', child: Text('EGP')),
                  DropdownMenuItem(value: 'USD', child: Text('USD')),
                ],
                onChanged: _saving
                    ? null
                    : (value) => setState(
                        () => _currency = value == '' ? null : value,
                      ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _total,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(labelText: 'Receipt total'),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: _transaction ?? '',
                decoration: const InputDecoration(
                  labelText: 'Link to existing expense',
                ),
                items: [
                  const DropdownMenuItem(
                    value: '',
                    child: Text('Leave unlinked'),
                  ),
                  for (final item in confirmed)
                    DropdownMenuItem(
                      value: item.transactionId,
                      child: Text(
                        '${item.merchant} · ${displayAmount(item.currency, item.amountMinor)} · ${dates.formatShortDate(cairoDay(item.occurredAt))}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: _saving
                    ? null
                    : (value) => setState(
                        () => _transaction = value == '' ? null : value,
                      ),
              ),
              const SizedBox(height: 16),
              if (_error case final String error) Text(error),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(
                  _transaction == null ? 'Approve details' : 'Approve and link',
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
