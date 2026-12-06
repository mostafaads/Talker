import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'cross_currency_evidence.dart';

class CrossCurrencyEvidencePage extends StatefulWidget {
  const CrossCurrencyEvidencePage({
    super.key,
    required this.merchant,
    required this.load,
  });

  final String merchant;
  final Future<CardRateObservation?> Function() load;

  @override
  State<CrossCurrencyEvidencePage> createState() =>
      _CrossCurrencyEvidencePageState();
}

class _CrossCurrencyEvidencePageState extends State<CrossCurrencyEvidencePage> {
  late Future<CardRateObservation?> _observation = widget.load();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Receipt and exchange rate')),
    body: FutureBuilder<CardRateObservation?>(
      future: _observation,
      builder: (context, snapshot) {
        final loading = snapshot.connectionState != ConnectionState.done;
        final error = snapshot.error;
        final observation = snapshot.data;
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              widget.merchant,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            if (loading)
              const LinearProgressIndicator(
                semanticsLabel: 'Loading receipt and rate details',
              )
            else if (error != null) ...[
              Text(switch (error) {
                CrossCurrencyReadError(status: 401) =>
                  'The desktop rejected the sync token.',
                CrossCurrencyReadError(status: 404) =>
                  'Receipt and rate details are unavailable on this desktop.',
                _ =>
                  'Could not load receipt and rate details. Try again when the desktop is available.',
              }),
              if (error is! CrossCurrencyReadError || error.status != 404)
                OutlinedButton(
                  onPressed: () => setState(() => _observation = widget.load()),
                  child: const Text('Retry'),
                ),
            ] else if (observation == null)
              const Text(
                'There is no linked foreign-currency receipt for this transaction.',
              )
            else
              _ObservationDetails(observation: observation),
          ],
        );
      },
    ),
  );
}

class _ObservationDetails extends StatelessWidget {
  const _ObservationDetails({required this.observation});

  final CardRateObservation observation;

  @override
  Widget build(BuildContext context) {
    final dates = MaterialLocalizations.of(context);
    final fee = observation.fee;
    return TalkerPanel(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          ListTile(
            title: const Text('Receipt amount'),
            subtitle: Text(formatEvidenceAmount(observation.receipt)),
          ),
          ListTile(
            title: const Text('Posted card charge'),
            subtitle: Text(
              '${formatEvidenceAmount(observation.debit)} · Counted in Spending',
            ),
          ),
          ListTile(
            title: Text(
              fee == null ? 'Effective card rate' : 'Observed card conversion',
            ),
            subtitle: Text(observation.rateLabel),
          ),
          if (fee != null)
            ListTile(
              title: const Text('Card fee'),
              subtitle: Text(
                '${formatEvidenceAmount(fee.amount)} · ${fee.included ? 'Included in the charge' : 'Posted separately'}',
              ),
            ),
          ListTile(
            title: const Text('Transaction date'),
            subtitle: Text(
              '${dates.formatMediumDate(observation.transactionDay)} · Cairo time',
            ),
          ),
          if (observation.postedDay case final posted?)
            ListTile(
              title: const Text('Bank posting date'),
              subtitle: Text(dates.formatMediumDate(posted)),
            ),
        ],
      ),
    );
  }
}
