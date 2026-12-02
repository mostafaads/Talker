import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'cash_flow.dart';
import 'income.dart';
import 'ledger.dart';
import 'sync.dart';

typedef _Statement = ({
  bool complete,
  List<CashFlowRecord> entries,
  List<LedgerEntry> local,
  List<IncomeSource> sources,
  List<PendingIncome> income,
});

class CashFlowPage extends StatefulWidget {
  const CashFlowPage({
    super.key,
    required this.store,
    required this.statementRevision,
    required this.outbox,
    required this.endpoint,
    required this.period,
    required this.range,
    required this.refreshSync,
  });

  final AndroidCashFlow store;
  final ValueListenable<int> statementRevision;
  final Outbox outbox;
  final Uri? endpoint;
  final SpendingPeriod period;
  final SpendingRange range;
  final Future<void> Function() refreshSync;

  @override
  State<CashFlowPage> createState() => _CashFlowPageState();
}

class _CashFlowPageState extends State<CashFlowPage> {
  late SpendingPeriod _period = widget.period;
  late SpendingRange _range = widget.range;
  late Future<_Statement> _statement = _load();
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    widget.statementRevision.addListener(_statementChanged);
  }

  @override
  void dispose() {
    widget.statementRevision.removeListener(_statementChanged);
    super.dispose();
  }

  void _statementChanged() {
    if (_refreshing) return;
    _reloadStatement();
  }

  void _reloadStatement() {
    final next = _load();
    setState(() {
      _statement = next;
    });
  }

  Future<_Statement> _load() async {
    final origin = widget.endpoint?.origin;
    final statement = origin == null
        ? (complete: false, entries: <CashFlowRecord>[])
        : await widget.store.statement(origin);
    return (
      complete: statement.complete,
      entries: statement.entries,
      local: await widget.outbox.ledger(),
      sources: origin == null
          ? <IncomeSource>[]
          : await widget.store.incomeSources(origin),
      income: origin == null
          ? <PendingIncome>[]
          : await widget.store.pendingIncome(origin),
    );
  }

  Future<void> _addIncome(List<IncomeSource> sources) async {
    final origin = widget.endpoint?.origin;
    if (origin == null) return;
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) =>
          _IncomeForm(sources: sources, store: widget.store, endpoint: origin),
    );
    if (saved != true || !mounted) return;
    _reloadStatement();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      await widget.refreshSync();
    } finally {
      if (mounted) {
        final next = _load();
        setState(() {
          _statement = next;
          _refreshing = false;
        });
      }
    }
  }

  Future<void> _select(SpendingPeriod period) async {
    final now = DateTime.now();
    if (period != SpendingPeriod.custom) {
      setState(() {
        _period = period;
        _range = SpendingRange.forPeriod(period, now);
      });
      return;
    }
    final today = cairoDay(now);
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: today,
      currentDate: today,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _period = period;
      _range = SpendingRange(picked.start, picked.end);
    });
  }

  @override
  Widget build(BuildContext context) {
    final dates = MaterialLocalizations.of(context);
    final start = dates.formatShortDate(_range.start);
    final end = dates.formatShortDate(_range.end);
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Cash flow'),
        actions: [
          IconButton(
            onPressed: _refreshing ? null : _refresh,
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh cash flow',
          ),
        ],
      ),
      body: FutureBuilder(
        future: _statement,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: OutlinedButton(
                onPressed: _refresh,
                child: const Text('Retry loading cash flow'),
              ),
            );
          }
          final statement = snapshot.data;
          if (statement == null) {
            return const Center(child: CircularProgressIndicator());
          }
          final summary = CashFlowSummary(
            statement.entries,
            statement.local,
            _range,
          );
          final currencies = summary.totals.keys.toList()..sort();
          final sourceLabels = {
            for (final source in statement.sources) source.id: source.label,
          };
          final confirmed = statement.entries
              .map((entry) => entry.eventId)
              .toSet();
          final pending =
              statement.income
                  .where(
                    (entry) =>
                        _range.contains(entry.occurredAt) &&
                        !confirmed.contains(entry.id),
                  )
                  .toList()
                ..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
            children: [
              Wrap(
                spacing: 8,
                children: [
                  for (final period in SpendingPeriod.values)
                    ChoiceChip(
                      label: Text(period.label),
                      selected: _period == period,
                      onSelected: (_) => _select(period),
                    ),
                ],
              ),
              Text('${start == end ? start : '$start – $end'} · Cairo time'),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: widget.endpoint == null
                    ? null
                    : () => _addIncome(statement.sources),
                icon: const Icon(Icons.add),
                label: const Text('Add income'),
              ),
              if (widget.endpoint == null)
                const Text('Set a desktop URL in Sync to save income.'),
              const SizedBox(height: 12),
              if (!statement.complete)
                const TalkerPanel(
                  child: Text(
                    'Sync with a desktop that supports cash flow to load the complete statement.',
                  ),
                )
              else if (currencies.isEmpty)
                const TalkerPanel(child: Text('No cash flow in this period.')),
              for (final currency in currencies)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _CurrencyStatement(
                    code: currency,
                    totals: summary.totals[currency]!,
                    complete: statement.complete,
                  ),
                ),
              if (summary.incomeBySource.isNotEmpty) ...[
                Text('Income by source', style: text.titleLarge),
                for (final currency in currencies)
                  if (summary.incomeBySource[currency] case final amounts?)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _IncomeBreakdown(
                        currency: currency,
                        amounts: amounts,
                        sourceLabels: sourceLabels,
                      ),
                    ),
              ],
              if (pending.isNotEmpty) ...[
                Text('Pending income', style: text.titleLarge),
                for (final entry in pending)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(entry.label),
                    subtitle: Text(switch (entry.status) {
                      'blocked' => 'Needs attention',
                      'sent' => 'Waiting for the synced statement',
                      _ => '${entry.sourceLabel} · Saved on this phone',
                    }),
                    trailing: Text(displayAmount(entry.currency, entry.amount)),
                  ),
              ],
              if (summary.entries.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text('Transactions', style: text.titleLarge),
                for (final entry in summary.entries)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(entry.label),
                    subtitle: Text(
                      '${_kindLabel(entry.kind)} · ${dates.formatShortDate(cairoDay(entry.occurredAt))}',
                    ),
                    trailing: Text(displayAmount(entry.currency, entry.amount)),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }

  String _kindLabel(CashFlowKind kind) => switch (kind) {
    CashFlowKind.income => 'Income',
    CashFlowKind.expense => 'Expense',
    CashFlowKind.refund => 'Refund',
    CashFlowKind.transfer => 'Transfer',
  };
}

class _IncomeBreakdown extends StatelessWidget {
  const _IncomeBreakdown({
    required this.currency,
    required this.amounts,
    required this.sourceLabels,
  });

  final String currency;
  final Map<String, int> amounts;
  final Map<String, String> sourceLabels;

  @override
  Widget build(BuildContext context) {
    final sorted = amounts.entries.toList()
      ..sort((a, b) {
        final byAmount = b.value.compareTo(a.value);
        return byAmount == 0 ? a.key.compareTo(b.key) : byAmount;
      });
    return TalkerPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(currency, style: Theme.of(context).textTheme.titleMedium),
          for (final entry in sorted)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      sourceLabels[entry.key] ?? 'Unavailable source name',
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      displayAmount(currency, entry.value),
                      textAlign: TextAlign.end,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _CurrencyStatement extends StatelessWidget {
  const _CurrencyStatement({
    required this.code,
    required this.totals,
    required this.complete,
  });

  final String code;
  final CashFlowTotals totals;
  final bool complete;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return TalkerPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(code, style: text.titleLarge),
          if (complete) ...[
            _amountRow(context, 'Money in', totals.moneyIn),
            _amountRow(context, 'Money out', totals.moneyOut),
            const Divider(),
            _amountRow(
              context,
              'Net cash flow',
              totals.moneyIn - totals.moneyOut,
            ),
          ],
          if (totals.queued > 0)
            _amountRow(context, 'Awaiting sync', totals.queued),
          if (totals.blocked > 0)
            _amountRow(context, 'Needs attention', totals.blocked),
        ],
      ),
    );
  }

  Widget _amountRow(BuildContext context, String label, int amount) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          Expanded(child: Text(label)),
          Flexible(
            child: Text(
              displayAmount(code, amount),
              textAlign: TextAlign.end,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
        ],
      ),
    );
  }
}

class _IncomeForm extends StatefulWidget {
  const _IncomeForm({
    required this.sources,
    required this.store,
    required this.endpoint,
  });

  final List<IncomeSource> sources;
  final AndroidCashFlow store;
  final String endpoint;

  @override
  State<_IncomeForm> createState() => _IncomeFormState();
}

class _IncomeFormState extends State<_IncomeForm> {
  final _form = GlobalKey<FormState>();
  final _amount = TextEditingController();
  final _sourceLabel = TextEditingController();
  final _label = TextEditingController();
  late String _sourceId = widget.sources.firstOrNull?.id ?? '';
  String _currency = 'EGP';
  DateTime _day = cairoDay(DateTime.now());
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _sourceLabel.dispose();
    _label.dispose();
    super.dispose();
  }

  Future<void> _selectDay() async {
    final today = cairoDay(DateTime.now());
    final day = await showDatePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: today,
      initialDate: _day,
      currentDate: today,
    );
    if (day != null && mounted) {
      setState(() => _day = DateTime.utc(day.year, day.month, day.day));
    }
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final source = _sourceId.isEmpty
        ? null
        : widget.sources.firstWhere((source) => source.id == _sourceId);
    final sourceLabel = source?.label ?? _sourceLabel.text.trim();
    final label = _label.text.trim();
    final now = DateTime.now();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.store.stageIncome(
        widget.endpoint,
        sourceId: source?.id,
        newSource: source == null ? sourceLabel : null,
        label: label.isEmpty ? sourceLabel : label,
        amount: parseEgp(_amount.text)!,
        currency: _currency,
        occurredAt: _day == cairoDay(now) ? now : cairoNoon(_day),
      );
      if (mounted) Navigator.of(context).pop(true);
    } on Exception {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'Could not save this income. Try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      title: const Text('Add income'),
      scrollable: true,
      content: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<String>(
              initialValue: _sourceId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Income source'),
              items: [
                for (final source in widget.sources)
                  DropdownMenuItem(
                    value: source.id,
                    child: Text(source.label, overflow: TextOverflow.ellipsis),
                  ),
                const DropdownMenuItem(
                  value: '',
                  child: Text('New income source'),
                ),
              ],
              onChanged: _saving
                  ? null
                  : (value) => setState(() => _sourceId = value!),
            ),
            if (_sourceId.isEmpty)
              TextFormField(
                controller: _sourceLabel,
                enabled: !_saving,
                decoration: const InputDecoration(labelText: 'Source name'),
                maxLength: 120,
                validator: (value) =>
                    (value ?? '').trim().isEmpty ? 'Enter a source name' : null,
              ),
            TextFormField(
              controller: _label,
              enabled: !_saving,
              decoration: const InputDecoration(
                labelText: 'Description (optional)',
              ),
              maxLength: 120,
            ),
            TextFormField(
              controller: _amount,
              enabled: !_saving,
              decoration: const InputDecoration(labelText: 'Amount'),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              validator: (value) =>
                  parseEgp(value ?? '') == null ? 'Enter a valid amount' : null,
            ),
            DropdownButtonFormField<String>(
              initialValue: _currency,
              decoration: const InputDecoration(labelText: 'Currency'),
              items: const [
                DropdownMenuItem(value: 'EGP', child: Text('EGP')),
                DropdownMenuItem(value: 'USD', child: Text('USD')),
              ],
              onChanged: _saving
                  ? null
                  : (value) => setState(() => _currency = value!),
            ),
            TextButton(
              onPressed: _saving ? null : _selectDay,
              child: Text(
                MaterialLocalizations.of(context).formatMediumDate(_day),
              ),
            ),
            if (_error case final message?) Text(message),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving…' : 'Save income'),
        ),
      ],
    ),
  );
}
