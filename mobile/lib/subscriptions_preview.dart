import 'package:flutter/material.dart';

import 'ledger.dart';

enum SubscriptionFrequency { weekly, monthly, yearly }

typedef SubscriptionOccurrence = ({
  String id,
  String label,
  DateTime dueOn,
  int? amountMinor,
  String? currency,
});

/// Preview for already-filtered fixture results. Null frequencies mean All.
class SubscriptionsPreview extends StatefulWidget {
  const SubscriptionsPreview({
    super.key,
    required this.now,
    required this.lastSelectableDate,
    required this.occurrencesFor,
  });

  final DateTime now;
  final DateTime lastSelectableDate;
  final List<SubscriptionOccurrence> Function(
    SpendingRange range,
    Set<SubscriptionFrequency>? frequencies,
  )
  occurrencesFor;

  @override
  State<SubscriptionsPreview> createState() => _SubscriptionsPreviewState();
}

class _SubscriptionsPreviewState extends State<SubscriptionsPreview> {
  late var _range = SpendingRange.forPeriod(SpendingPeriod.month, widget.now);
  Set<SubscriptionFrequency>? _frequencies;

  Future<void> _chooseDates() async {
    final dates = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: widget.lastSelectableDate,
      currentDate: cairoDay(widget.now),
    );
    if (dates == null || !mounted) return;
    setState(() => _range = SpendingRange(dates.start, dates.end));
  }

  @override
  Widget build(BuildContext context) {
    final dates = MaterialLocalizations.of(context);
    final rows = widget.occurrencesFor(_range, _frequencies);
    const labels = {
      SubscriptionFrequency.weekly: 'Weekly',
      SubscriptionFrequency.monthly: 'Monthly',
      SubscriptionFrequency.yearly: 'Yearly',
    };
    return Scaffold(
      appBar: AppBar(title: const Text('Subscriptions')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          OutlinedButton(
            onPressed: _chooseDates,
            child: const Text('Custom dates'),
          ),
          Text(
            '${dates.formatShortDate(_range.start)} – ${dates.formatShortDate(_range.end)} · Cairo',
          ),
          Wrap(
            spacing: 8,
            children: [
              FilterChip(
                label: const Text('All'),
                selected: _frequencies == null,
                onSelected: (_) => setState(() => _frequencies = null),
              ),
              for (final frequency in SubscriptionFrequency.values)
                FilterChip(
                  label: Text(labels[frequency]!),
                  selected: _frequencies?.contains(frequency) ?? false,
                  onSelected: (selected) {
                    final next = {...?_frequencies};
                    if (selected) {
                      next.add(frequency);
                    } else {
                      next.remove(frequency);
                    }
                    setState(() => _frequencies = Set.unmodifiable(next));
                  },
                ),
            ],
          ),
          if (rows.isEmpty)
            const Text('No confirmed subscription dates in this selection.'),
          for (final row in rows)
            ListTile(
              key: ValueKey(row.id),
              title: Text(row.label),
              subtitle: Text(dates.formatShortDate(row.dueOn)),
              trailing: row.amountMinor != null && row.currency != null
                  ? Text(displayAmount(row.currency!, row.amountMinor!))
                  : null,
            ),
        ],
      ),
    );
  }
}
