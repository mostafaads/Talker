import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'cash_flow.dart';
import 'ledger.dart';
import 'sync.dart';

class CashFlowPage extends StatefulWidget {
  const CashFlowPage({
    super.key,
    required this.store,
    required this.outbox,
    required this.endpoint,
    required this.period,
    required this.range,
    required this.refreshSync,
  });

  final AndroidCashFlow store;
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
  late Future<
    ({bool complete, List<CashFlowRecord> entries, List<LedgerEntry> local})
  >
  _statement = _load();
  bool _refreshing = false;

  Future<
    ({bool complete, List<CashFlowRecord> entries, List<LedgerEntry> local})
  >
  _load() async {
    final endpoint = widget.endpoint;
    final statement = endpoint == null
        ? (complete: false, entries: <CashFlowRecord>[])
        : await widget.store.statement(endpoint.origin);
    return (
      complete: statement.complete,
      entries: statement.entries,
      local: await widget.outbox.ledger(),
    );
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
