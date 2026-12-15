import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'ledger.dart';
import 'spending_view.dart' show SpendingPeriodControl;

typedef InstallmentPurchase = ({
  String purchaseId,
  String label,
  String currency,
  int? principalMinor,
  int? financingFeeMinor,
  int totalPaidMinor,
});

typedef InstallmentFeeSummary = ({
  String currency,
  int feesPaidMinor,
  int? originalProductCostMinor,
  String? extraPercent,
  int unresolvedFeePaymentCount,
});

typedef InstallmentPeriodResult = ({
  List<InstallmentPurchase> items,
  List<InstallmentFeeSummary> fees,
});

/// Displays supplied period results. This preview has no live caller.
class InstallmentsPage extends StatelessWidget {
  const InstallmentsPage({
    super.key,
    required this.period,
    required this.range,
    required this.resultFor,
    this.now = DateTime.now,
  });

  final SpendingPeriod period;
  final SpendingRange range;
  final InstallmentPeriodResult? Function(SpendingRange) resultFor;
  final DateTime Function() now;

  @override
  Widget build(BuildContext context) => _InstallmentPeriodView(
    initialPeriod: period,
    initialRange: range,
    resultFor: resultFor,
    now: now,
  );
}

class _InstallmentPeriodView extends StatefulWidget {
  const _InstallmentPeriodView({
    required this.initialPeriod,
    required this.initialRange,
    required this.resultFor,
    required this.now,
    this.feesOnly = false,
  });

  final SpendingPeriod initialPeriod;
  final SpendingRange initialRange;
  final InstallmentPeriodResult? Function(SpendingRange) resultFor;
  final DateTime Function() now;
  final bool feesOnly;

  @override
  State<_InstallmentPeriodView> createState() => _InstallmentPeriodViewState();
}

class _InstallmentPeriodViewState extends State<_InstallmentPeriodView> {
  late var _period = widget.initialPeriod;
  late var _range = widget.initialRange;

  Future<void> _select(SpendingPeriod period) async {
    final now = widget.now();
    if (period != SpendingPeriod.custom) {
      setState(() {
        _period = period;
        _range = SpendingRange.forPeriod(period, now);
      });
      return;
    }
    final today = cairoDay(now);
    final dates = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: today,
      currentDate: today,
    );
    if (dates == null || !mounted) return;
    setState(() {
      _period = period;
      _range = SpendingRange(dates.start, dates.end);
    });
  }

  @override
  Widget build(BuildContext context) {
    final result = widget.resultFor(_range);
    final dates = MaterialLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.feesOnly ? 'Financing fees' : 'Installments'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          SpendingPeriodControl(
            period: _period,
            onSelect: _select,
            options: const [
              SpendingPeriod.week,
              SpendingPeriod.month,
              SpendingPeriod.custom,
            ],
          ),
          Text(
            '${dates.formatShortDate(_range.start)} – ${dates.formatShortDate(_range.end)} · Cairo',
          ),
          if (!widget.feesOnly)
            TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => _InstallmentPeriodView(
                    initialPeriod: _period,
                    initialRange: _range,
                    resultFor: widget.resultFor,
                    now: widget.now,
                    feesOnly: true,
                  ),
                ),
              ),
              child: const Text('Financing fees'),
            ),
          if (result == null)
            const Text('Results unavailable for this period.')
          else if (widget.feesOnly) ...[
            if (result.fees.isEmpty)
              const Text('No financing fees for this period.'),
            for (final fee in result.fees)
              TalkerPanel(
                child: Column(
                  children: [
                    _value(
                      'Financing fees paid',
                      _amount(fee.currency, fee.feesPaidMinor),
                    ),
                    if (fee.unresolvedFeePaymentCount > 0)
                      Text(
                        'Unresolved fee payments · ${fee.unresolvedFeePaymentCount}',
                      ),
                    _value(
                      'Original product cost',
                      _amount(fee.currency, fee.originalProductCostMinor),
                    ),
                    _value(
                      'Paid extra in this period',
                      fee.extraPercent == null
                          ? 'Unavailable'
                          : '${fee.extraPercent}% extra',
                    ),
                  ],
                ),
              ),
          ] else ...[
            if (result.items.isEmpty)
              const Text('No cleared installments for this period.'),
            for (final purchase in result.items)
              TalkerPanel(
                key: ValueKey((purchase.purchaseId, purchase.currency)),
                child: Column(
                  children: [
                    Text(
                      purchase.label,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    _value(
                      'Cleared principal',
                      _amount(purchase.currency, purchase.principalMinor),
                    ),
                    _value(
                      'Financing fees paid',
                      _amount(purchase.currency, purchase.financingFeeMinor),
                    ),
                    _value(
                      'Total paid',
                      _amount(purchase.currency, purchase.totalPaidMinor),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

String _amount(String currency, int? minor) =>
    minor == null ? 'Unavailable' : displayAmount(currency, minor);

Widget _value(String label, String value) => ListTile(
  contentPadding: EdgeInsets.zero,
  title: Text(label),
  trailing: Text(value),
);
