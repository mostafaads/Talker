import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'ledger.dart';
import 'purchase_anomaly_api.dart';

class PurchaseAnomalyReviewPage extends StatefulWidget {
  const PurchaseAnomalyReviewPage({
    super.key,
    required this.api,
    required this.loadLedger,
  });

  final PurchaseAnomalyApi api;
  final Future<List<LedgerEntry>> Function() loadLedger;

  @override
  State<PurchaseAnomalyReviewPage> createState() =>
      _PurchaseAnomalyReviewPageState();
}

class _PurchaseAnomalyReviewPageState extends State<PurchaseAnomalyReviewPage> {
  late final _ledger = widget.loadLedger();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Spending hints')),
    body: FutureBuilder<List<LedgerEntry>>(
      future: _ledger,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(child: Text('Could not read synced purchases.'));
        }
        final rows = snapshot.data;
        if (rows == null) {
          return const Center(child: CircularProgressIndicator());
        }
        final purchases = {
          for (final row in rows)
            if (row.status == 'confirmed' && row.transactionId != null)
              row.transactionId!: row,
        };
        if (purchases.isEmpty) {
          return const Center(
            child: Text('Sync purchases to review spending hints.'),
          );
        }
        final ordered = purchases.values.toList()
          ..sort((left, right) => right.occurredAt.compareTo(left.occurredAt));
        return ListView.builder(
          padding: const EdgeInsets.all(20),
          itemCount: ordered.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return const Text(
                'Choose a purchase to check for advisory hints.',
              );
            }
            final purchase = ordered[index - 1];
            return _purchaseTile(
              context,
              purchase,
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => _PurchaseHints(
                    load: () => widget.api.load(purchase.transactionId!),
                    purchases: purchases,
                  ),
                ),
              ),
            );
          },
        );
      },
    ),
  );
}

class _PurchaseHints extends StatefulWidget {
  const _PurchaseHints({required this.load, required this.purchases});

  final Future<List<PurchaseAnomaly>?> Function() load;
  final Map<String, LedgerEntry> purchases;

  @override
  State<_PurchaseHints> createState() => _PurchaseHintsState();
}

class _PurchaseHintsState extends State<_PurchaseHints> {
  late final _hints = widget.load();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Purchase hints')),
    body: FutureBuilder<List<PurchaseAnomaly>?>(
      future: _hints,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final hints = snapshot.data;
        if (hints == null) {
          return const Center(
            child: Text('Spending hints are unavailable for this purchase.'),
          );
        }
        if (hints.isEmpty) {
          return const Center(
            child: Text('No spending hints for this purchase.'),
          );
        }
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            for (final hint in hints)
              TalkerPanel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(switch (hint.reason) {
                      PurchaseAnomalyReason.repeatedAmount => 'Repeated amount',
                      PurchaseAnomalyReason.highFrequency => 'Purchase burst',
                    }, style: Theme.of(context).textTheme.titleLarge),
                    Text(switch (hint.reason) {
                      PurchaseAnomalyReason.repeatedAmount =>
                        'These purchases share the same amount and currency.',
                      PurchaseAnomalyReason.highFrequency =>
                        'These purchases occurred close together.',
                    }),
                    for (final id in hint.purchases)
                      if (widget.purchases[id] case final purchase?)
                        _purchaseTile(context, purchase)
                      else
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Purchase details unavailable'),
                          subtitle: Text(id),
                        ),
                  ],
                ),
              ),
          ],
        );
      },
    ),
  );
}

Widget _purchaseTile(
  BuildContext context,
  LedgerEntry purchase, {
  VoidCallback? onTap,
}) {
  final localizations = MaterialLocalizations.of(context);
  final minute = cairoMinuteOfDay(purchase.occurredAt);
  final time = TimeOfDay(
    hour: minute ~/ 60,
    minute: minute % 60,
  ).format(context);
  final day = localizations.formatShortDate(cairoDay(purchase.occurredAt));
  return ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(purchase.merchant),
    subtitle: Text('$day · $time Cairo'),
    trailing: Text(displayAmount(purchase.currency, purchase.amountMinor)),
    onTap: onTap,
  );
}
