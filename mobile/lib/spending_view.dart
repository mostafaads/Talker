import 'package:flutter/material.dart';
import 'category_tree_api.dart';

import 'app_theme.dart';
import 'ledger.dart';
import 'spending_api.dart';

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
    required this.onOpenSafetyNet,
    required this.onOpenCashFlow,
    required this.onReviewCategory,
    this.onReviewCrossCurrency,
    this.onReviewReceiptSplit,
    this.expenseNodes = const {},
    this.desktopTotals,
    this.totalsNotice,
    required this.localError,
  });

  final bool showHistory;
  final SpendingPeriod period;
  final SpendingRange range;
  final SpendingSummary summary;
  final String? category;
  final ValueChanged<SpendingPeriod> onSelectPeriod;
  final void Function([String? category]) onOpenHistory;
  final VoidCallback onOpenSafetyNet;
  final VoidCallback onOpenCashFlow;
  final ValueChanged<LedgerEntry> onReviewCategory;
  final ValueChanged<LedgerEntry>? onReviewCrossCurrency;
  final ValueChanged<LedgerEntry>? onReviewReceiptSplit;
  final Map<String, CategoryNode> expenseNodes;
  final SpendingTotals? desktopTotals;
  final String? totalsNotice;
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
    final remote = desktopTotals?.byCurrency;
    final currencies =
        {
          ...?remote?.keys,
          for (final entry in summary.byCurrency.entries)
            if (remote == null ||
                entry.value.queued != 0 ||
                entry.value.blocked != 0)
              entry.key,
        }.toList()..sort(
          (a, b) => (a == 'EGP' ? '' : a).compareTo(b == 'EGP' ? '' : b),
        );
    final confirmed = {
      for (final currency in currencies.isEmpty ? ['EGP'] : currencies)
        currency: remote == null
            ? summary.byCurrency[currency]?.confirmed ?? 0
            : remote[currency]?.total ?? 0,
    };
    Map<String, int> byCategory(String code) =>
        (remote == null
            ? summary.byCurrency[code]?.byCategory
            : remote[code]?.categories) ??
        const {};
    final breakdownCurrencies = currencies
        .where(
          (code) =>
              byCategory(code).isNotEmpty ||
              summary.byCurrency[code]?.queuedByCategory.isNotEmpty == true,
        )
        .toList();

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
          sliver: SliverList.list(
            children: [
              Text(
                showHistory ? 'Transactions' : 'Your spending',
                style: text.headlineMedium,
              ),
              const SizedBox(height: 14),
              SpendingPeriodControl(period: period, onSelect: onSelectPeriod),
              const SizedBox(height: 11),
              Row(
                children: [
                  const Icon(
                    Icons.calendar_today_outlined,
                    size: 14,
                    color: mutedInk,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      '${start == end ? start : '$start – $end'} · Cairo time',
                      style: text.bodySmall?.copyWith(color: mutedInk),
                    ),
                  ),
                ],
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
                _SummaryCard(
                  confirmed: confirmed,
                  balances: summary.byCurrency,
                ),
                if (totalsNotice case final notice?)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      notice,
                      style: text.bodySmall?.copyWith(color: mutedInk),
                    ),
                  ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Wrap(
                    spacing: 6,
                    children: [
                      TextButton.icon(
                        onPressed: onOpenCashFlow,
                        icon: const Icon(Icons.swap_vert, size: 19),
                        label: const Text('Cash flow'),
                      ),
                      TextButton.icon(
                        onPressed: onOpenSafetyNet,
                        icon: const Icon(Icons.savings_outlined, size: 19),
                        label: const Text('Safety net'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text('By category', style: text.titleLarge),
                const SizedBox(height: 10),
                if (breakdownCurrencies.isEmpty)
                  const TalkerPanel(
                    child: Row(
                      children: [
                        _CategoryIcon(id: uncategorized),
                        SizedBox(width: 12),
                        Expanded(
                          child: Text('Spending by category will appear here.'),
                        ),
                      ],
                    ),
                  )
                else
                  for (final code in breakdownCurrencies) ...[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(
                        code,
                        style: text.labelMedium?.copyWith(color: mutedInk),
                      ),
                    ),
                    _CategoryBreakdown(
                      currency: code,
                      confirmed: confirmed[code]!,
                      byCategory: byCategory(code),
                      queuedByCategory:
                          summary.byCurrency[code]?.queuedByCategory ??
                          const {},
                      onSelected: remote == null ? onOpenHistory : null,
                    ),
                    if (remote?[code]?.nodes case final totals?
                        when totals.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      _CustomBreakdown(
                        currency: code,
                        totals: totals,
                        nodes: expenseNodes,
                      ),
                    ],
                    const SizedBox(height: 12),
                  ],
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: Text('Recent activity', style: text.titleLarge),
                    ),
                    if (rows.isNotEmpty)
                      TextButton(
                        onPressed: onOpenHistory,
                        child: const Text('View all'),
                      ),
                  ],
                ),
              ],
              if (rows.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: TalkerPanel(
                    child: Text(
                      showHistory && category != null
                          ? 'No expenses match this category.'
                          : !showHistory &&
                                (remote?.values.any(
                                      (currency) => currency.total > 0,
                                    ) ??
                                    false)
                          ? 'Transaction history is still syncing.'
                          : 'No expenses in this period.',
                    ),
                  ),
                ),
            ],
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 96),
          sliver: SliverList.builder(
            itemCount: rows.length,
            itemBuilder: (context, index) {
              final row = rows[index];
              final day = cairoDay(row.occurredAt);
              final newDay =
                  showHistory &&
                  (index == 0 || day != cairoDay(rows[index - 1].occurredAt));
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (newDay)
                    Padding(
                      padding: EdgeInsets.only(
                        top: index == 0 ? 4 : 12,
                        bottom: 8,
                      ),
                      child: Text(
                        dates.formatFullDate(day),
                        style: text.labelMedium?.copyWith(color: mutedInk),
                      ),
                    ),
                  _LedgerRow(
                    entry: row,
                    onReviewCategory: onReviewCategory,
                    onReviewCrossCurrency: onReviewCrossCurrency,
                    onReviewReceiptSplit: onReviewReceiptSplit,
                    category: expenseCategoryLabel((
                      fallback: row.categoryId,
                      node: row.categoryNodeId,
                    ), expenseNodes),
                  ),
                  const SizedBox(height: 8),
                ],
              );
            },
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
        backgroundColor: canvasCard,
        side: const BorderSide(color: line),
        label: Text(
          category == null ? 'All categories' : categoryLabel(category!),
        ),
        avatar: const Icon(Icons.filter_list_rounded, size: 18),
      ),
    );
  }
}

class SpendingPeriodControl extends StatelessWidget {
  const SpendingPeriodControl({
    super.key,
    required this.period,
    required this.onSelect,
    this.options = SpendingPeriod.values,
  });

  final SpendingPeriod period;
  final ValueChanged<SpendingPeriod> onSelect;
  final List<SpendingPeriod> options;

  @override
  Widget build(BuildContext context) => TalkerPanel(
    padding: const EdgeInsets.all(4),
    child: Row(
      children: [
        for (final option in options)
          Expanded(
            child: Semantics(
              selected: option == period,
              child: TextButton(
                onPressed: () => onSelect(option),
                style: TextButton.styleFrom(
                  backgroundColor: option == period ? mist : Colors.transparent,
                  foregroundColor: option == period ? deepGreen : mutedInk,
                  minimumSize: const Size(0, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  textStyle: const TextStyle(
                    fontFamily: 'DM Sans',
                    fontWeight: FontWeight.w700,
                  ),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(option.label),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.confirmed, required this.balances});
  final Map<String, int> confirmed;
  final Map<String, SpendingLocalCurrency> balances;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(26),
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [deepGreen, Color(0xff22624c)],
          ),
        ),
        child: Stack(
          children: [
            Positioned(
              top: -82,
              right: -56,
              child: ExcludeSemantics(
                child: SizedBox.square(
                  dimension: 260,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      for (final radius in [260.0, 218.0, 176.0, 134.0])
                        Container(
                          width: radius,
                          height: radius,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: const Color(0x268de3be)),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 19, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.account_balance_wallet_outlined,
                        size: 19,
                        color: mist,
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          'Confirmed spending',
                          style: text.titleSmall?.copyWith(
                            color: mist,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 7),
                  for (final entry in confirmed.entries)
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        displayAmount(entry.key, entry.value),
                        style: text.headlineLarge?.copyWith(
                          color: Colors.white,
                          fontSize: entry.key == confirmed.keys.first ? 40 : 28,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -1.5,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  if (balances.values.any(
                    (balance) => balance.queued != 0 || balance.blocked != 0,
                  )) ...[
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final entry in balances.entries) ...[
                          if (entry.value.queued != 0)
                            _QueuePill(
                              icon: Icons.schedule_rounded,
                              label:
                                  'Awaiting desktop sync · ${displayAmount(entry.key, entry.value.queued)}',
                            ),
                          if (entry.value.blocked != 0)
                            _QueuePill(
                              icon: Icons.priority_high_rounded,
                              label:
                                  'Sync needs attention · ${displayAmount(entry.key, entry.value.blocked)}',
                            ),
                        ],
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QueuePill extends StatelessWidget {
  const _QueuePill({required this.icon, required this.label});
  final IconData icon;
  final String label;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
    decoration: BoxDecoration(
      color: warmPaper,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: warmInk),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            label,
            style: Theme.of(
              context,
            ).textTheme.labelMedium?.copyWith(color: warmInk),
          ),
        ),
      ],
    ),
  );
}

class _CategoryIcon extends StatelessWidget {
  const _CategoryIcon({required this.id});
  final String id;

  @override
  Widget build(BuildContext context) {
    final (icon, background, foreground) = switch (id) {
      'groceries' => (Icons.shopping_basket_outlined, mist, deepGreen),
      'dining' => (Icons.restaurant_rounded, warmPaper, warmInk),
      'transport' => (
        Icons.directions_bus_outlined,
        const Color(0xffdeebf8),
        const Color(0xff304a69),
      ),
      'bills' => (
        Icons.receipt_outlined,
        const Color(0xffece5f6),
        const Color(0xff52436b),
      ),
      'health' => (
        Icons.favorite_border_rounded,
        const Color(0xfff8e3e6),
        const Color(0xff723e4a),
      ),
      'shopping' => (Icons.local_mall_outlined, const Color(0xffeee8df), ink),
      'entertainment' => (
        Icons.local_activity_outlined,
        const Color(0xfff7e6de),
        ink,
      ),
      _ => (Icons.label_outline_rounded, paper, mutedInk),
    };
    return ExcludeSemantics(
      child: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(icon, color: foreground, size: 20),
      ),
    );
  }
}

class _CategoryBreakdown extends StatelessWidget {
  const _CategoryBreakdown({
    required this.currency,
    required this.confirmed,
    required this.byCategory,
    required this.queuedByCategory,
    this.onSelected,
  });
  final String currency;
  final int confirmed;
  final Map<String, int> byCategory;
  final Map<String, int> queuedByCategory;
  final ValueChanged<String>? onSelected;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    int combined(String id) =>
        (byCategory[id] ?? 0) + (queuedByCategory[id] ?? 0);
    final ranked = {...byCategory.keys, ...queuedByCategory.keys}.toList()
      ..sort((a, b) => combined(b).compareTo(combined(a)));
    return TalkerPanel(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (final id in ranked) ...[
            if (id != ranked.first)
              const Divider(height: 1, indent: 65, endIndent: 16, color: line),
            InkWell(
              onTap: onSelected == null ? null : () => onSelected!(id),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _CategoryIcon(id: id),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  categoryLabel(id),
                                  style: text.titleSmall,
                                ),
                              ),
                              if (byCategory[id] case final int categoryTotal)
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 112,
                                  ),
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerRight,
                                    child: Text(
                                      displayAmount(currency, categoryTotal),
                                      style: text.titleSmall,
                                    ),
                                  ),
                                ),
                              if (onSelected != null) ...[
                                const SizedBox(width: 5),
                                const Icon(
                                  Icons.chevron_right_rounded,
                                  color: mutedInk,
                                  size: 18,
                                ),
                              ],
                            ],
                          ),
                          if (queuedByCategory[id] case final int queued)
                            Text(
                              'Awaiting sync · ${displayAmount(currency, queued)}',
                              style: text.bodySmall?.copyWith(color: mutedInk),
                            ),
                          if (confirmed > 0 && byCategory[id] != null) ...[
                            const SizedBox(height: 7),
                            LinearProgressIndicator(
                              value: (byCategory[id]! / confirmed).clamp(
                                0.0,
                                1.0,
                              ),
                              color: jade,
                              backgroundColor: mist,
                              minHeight: 4,
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _CustomBreakdown extends StatelessWidget {
  const _CustomBreakdown({
    required this.currency,
    required this.totals,
    required this.nodes,
  });
  final String currency;
  final Map<String, SpendingNodeTotal> totals;
  final Map<String, CategoryNode> nodes;

  @override
  Widget build(BuildContext context) {
    final known =
        [
          for (final id in totals.keys)
            if (nodes[id] case final node?) node,
        ]..sort(
          (a, b) =>
              categoryNodePath(a, nodes).compareTo(categoryNodePath(b, nodes)),
        );
    return TalkerPanel(
      padding: EdgeInsets.zero,
      child: ExpansionTile(
        key: PageStorageKey('spending-custom-$currency'),
        title: const Text('Custom categories'),
        subtitle: const Text('Included in the category totals above'),
        children: [
          for (final node in known)
            ListTile(
              dense: true,
              title: Text(categoryNodePath(node, nodes)),
              subtitle: Text(
                [
                  displayAmount(currency, totals[node.id]!.total),
                  if (totals[node.id]!.direct != totals[node.id]!.total)
                    'Direct ${displayAmount(currency, totals[node.id]!.direct)}',
                  if (node.archived) 'Archived',
                ].join(' · '),
              ),
            ),
          if (known.length != totals.length)
            const ListTile(
              dense: true,
              title: Text('Some category names are waiting for desktop sync.'),
            ),
        ],
      ),
    );
  }
}

class _LedgerRow extends StatelessWidget {
  const _LedgerRow({
    required this.entry,
    required this.onReviewCategory,
    this.onReviewCrossCurrency,
    this.onReviewReceiptSplit,
    required this.category,
  });
  final LedgerEntry entry;
  final ValueChanged<LedgerEntry> onReviewCategory;
  final ValueChanged<LedgerEntry>? onReviewCrossCurrency;
  final ValueChanged<LedgerEntry>? onReviewReceiptSplit;
  final String category;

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
    final text = Theme.of(context).textTheme;
    final date = MaterialLocalizations.of(
      context,
    ).formatShortDate(cairoDay(entry.occurredAt));
    final amount = displayAmount(entry.currency, entry.amountMinor);
    return TalkerPanel(
      padding: EdgeInsets.zero,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        leading: _CategoryIcon(id: entry.categoryId),
        title: Text(
          entry.merchant,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: text.titleSmall,
        ),
        subtitle: Text('$category · $_statusLabel', maxLines: 2),
        trailing: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 114),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              amount,
              style: text.labelLarge?.copyWith(
                color: entry.status == 'queued' ? warmInk : ink,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
        onTap: () => showModalBottomSheet<void>(
          context: context,
          showDragHandle: true,
          builder: (context) => SafeArea(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 24),
              children: [
                Text(entry.merchant, style: text.headlineSmall),
                const SizedBox(height: 6),
                Text(amount, style: text.headlineMedium),
                const SizedBox(height: 18),
                TalkerPanel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('$date · Cairo time'),
                      const SizedBox(height: 6),
                      Text(category),
                      Text(_statusLabel),
                      if (entry.source == 'manual_cash')
                        const Text('Manual cash'),
                      if (entry.status == 'confirmed' &&
                          entry.transactionId != null)
                        TextButton(
                          onPressed: () {
                            Navigator.of(context).pop();
                            onReviewCategory(entry);
                          },
                          child: const Text('Review category'),
                        ),
                      if (entry.status == 'confirmed' &&
                          entry.transactionId != null &&
                          onReviewCrossCurrency != null)
                        TextButton(
                          onPressed: () {
                            Navigator.of(context).pop();
                            onReviewCrossCurrency!(entry);
                          },
                          child: const Text('Receipt and exchange rate'),
                        ),
                      if (entry.status == 'confirmed' &&
                          entry.transactionId != null &&
                          onReviewReceiptSplit != null)
                        TextButton(
                          onPressed: () {
                            Navigator.of(context).pop();
                            onReviewReceiptSplit!(entry);
                          },
                          child: const Text('Receipt split'),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
