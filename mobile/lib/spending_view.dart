import 'package:flutter/material.dart';

import 'ledger.dart';

class SpendingView extends StatelessWidget {
  const SpendingView({
    super.key,
    required this.showHistory,
    required this.period,
    required this.range,
    required this.summary,
    required this.category,
    required this.onSelectPeriod,
    required this.onOpenHistory,
    required this.localError,
  });

  final bool showHistory;
  final SpendingPeriod period;
  final SpendingRange range;
  final SpendingSummary summary;
  final String? category;
  final ValueChanged<SpendingPeriod> onSelectPeriod;
  final void Function([String? category]) onOpenHistory;
  final bool localError;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final dates = MaterialLocalizations.of(context);
    final start = dates.formatShortDate(range.start);
    final end = dates.formatShortDate(range.end);
    final rows = showHistory
        ? summary.entries
              .where(
                (entry) => category == null || entry.categoryId == category,
              )
              .toList()
        : summary.entries.take(4).toList();

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          sliver: SliverList.list(
            children: [
              Text(
                showHistory ? 'Transactions' : 'Your spending',
                style: text.headlineMedium,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final option in SpendingPeriod.values)
                    ChoiceChip(
                      label: Text(option.label),
                      selected: option == period,
                      onSelected: (_) => onSelectPeriod(option),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                '${start == end ? start : '$start – $end'} · Cairo time',
                style: text.bodySmall,
              ),
              if (localError) ...[
                const SizedBox(height: 8),
                Text(
                  'Showing previously loaded expenses',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              const SizedBox(height: 18),
              if (showHistory)
                Align(alignment: Alignment.centerLeft, child: _categoryFilter())
              else ...[
                _SummaryCard(summary: summary),
                const SizedBox(height: 24),
                Text('By category', style: text.titleLarge),
                const SizedBox(height: 8),
                if (summary.byCategory.isEmpty &&
                    summary.queuedByCategory.isEmpty)
                  const Text('Spending by category will appear here.')
                else
                  _CategoryBreakdown(
                    summary: summary,
                    onSelected: onOpenHistory,
                  ),
                const SizedBox(height: 24),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Recent in this period',
                        style: text.titleLarge,
                      ),
                    ),
                    TextButton(
                      onPressed: onOpenHistory,
                      child: const Text('View all'),
                    ),
                  ],
                ),
              ],
              if (rows.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    category == null || !showHistory
                        ? 'No expenses in this period.'
                        : 'No expenses match this category.',
                  ),
                ),
            ],
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 96),
          sliver: SliverList.builder(
            itemCount: rows.length,
            itemBuilder: (context, index) => _LedgerRow(entry: rows[index]),
          ),
        ),
      ],
    );
  }

  Widget _categoryFilter() {
    return PopupMenuButton<String>(
      tooltip: 'Filter by category',
      onSelected: (value) => onOpenHistory(value.isEmpty ? null : value),
      itemBuilder: (context) {
        final allCategories = {
          ...categories.keys,
          ...summary.entries.map((entry) => entry.categoryId),
        };
        return [
          CheckedPopupMenuItem(
            value: '',
            checked: category == null,
            child: const Text('All categories'),
          ),
          for (final id in allCategories)
            CheckedPopupMenuItem(
              value: id,
              checked: category == id,
              child: Text(categoryLabel(id)),
            ),
        ];
      },
      child: Chip(
        label: Text(
          category == null ? 'All categories' : categoryLabel(category!),
        ),
        avatar: const Icon(Icons.filter_list),
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.summary});
  final SpendingSummary summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: colors.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Confirmed spending',
              style: theme.textTheme.titleMedium?.copyWith(
                color: colors.onPrimaryContainer,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              egp(summary.confirmed),
              style: theme.textTheme.headlineLarge?.copyWith(
                color: colors.onPrimaryContainer,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (summary.queued != 0 || summary.blocked != 0) ...[
              const SizedBox(height: 12),
              if (summary.queued != 0)
                Text('Awaiting desktop sync · ${egp(summary.queued)}'),
              if (summary.blocked != 0)
                Text('Sync needs attention · ${egp(summary.blocked)}'),
            ],
          ],
        ),
      ),
    );
  }
}

class _CategoryBreakdown extends StatelessWidget {
  const _CategoryBreakdown({required this.summary, required this.onSelected});
  final SpendingSummary summary;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    int combined(String id) =>
        (summary.byCategory[id] ?? 0) + (summary.queuedByCategory[id] ?? 0);
    final ranked = {
      ...summary.byCategory.keys,
      ...summary.queuedByCategory.keys,
    }.toList()..sort((a, b) => combined(b).compareTo(combined(a)));
    return Column(
      children: [
        for (final id in ranked)
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => onSelected(id),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 9),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text(categoryLabel(id))),
                      if (summary.byCategory[id] case final int confirmed)
                        Text(egp(confirmed), style: text.titleSmall),
                      const Icon(Icons.chevron_right, size: 18),
                    ],
                  ),
                  if (summary.queuedByCategory[id] case final int queued)
                    Text(
                      'Awaiting sync · ${egp(queued)}',
                      style: text.bodySmall,
                    ),
                  if (summary.confirmed > 0 &&
                      summary.byCategory[id] != null) ...[
                    const SizedBox(height: 6),
                    LinearProgressIndicator(
                      value: (summary.byCategory[id]! / summary.confirmed)
                          .clamp(0.0, 1.0),
                      minHeight: 5,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _LedgerRow extends StatelessWidget {
  const _LedgerRow({required this.entry});
  final LedgerEntry entry;

  String get _statusLabel => switch (entry.status) {
    'confirmed' => 'Confirmed',
    'queued' => 'Awaiting sync',
    'blocked' => 'Sync needs attention',
    'pending' => 'Pending',
    'reversed' => 'Reversed',
    'declined' => 'Declined',
    _ => entry.status,
  };

  @override
  Widget build(BuildContext context) {
    final date = MaterialLocalizations.of(
      context,
    ).formatShortDate(cairoDay(entry.occurredAt));
    final amount = displayAmount(entry.currency, entry.amountMinor);
    final category = categoryLabel(entry.categoryId);
    return ListTile(
      title: Text(entry.merchant, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text('$date · $category · $_statusLabel'),
      trailing: Text(amount),
      onTap: () => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (context) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 24),
            children: [
              Text(
                entry.merchant,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 6),
              Text(amount, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              Text('$date · Cairo time'),
              Text(category),
              Text(_statusLabel),
              if (entry.source == 'manual_cash') const Text('Manual cash'),
            ],
          ),
        ),
      ),
    );
  }
}
