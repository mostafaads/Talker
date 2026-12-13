import 'dart:convert';

import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'cross_currency_evidence.dart';
import 'sync.dart' show AndroidOutbox;

typedef _PendingMatch = ({String id, String payload});
typedef _Review = ({CrossCurrencyDetail? detail, _PendingMatch? pending});

class CrossCurrencyEvidencePage extends StatefulWidget {
  const CrossCurrencyEvidencePage({
    super.key,
    required this.merchant,
    required this.load,
    this.approve,
    this.origin,
    this.transaction,
    this.charge,
  });

  final String merchant;
  final Future<CrossCurrencyDetail> Function() load;
  final Future<CardRateObservation> Function(String, String)? approve;
  final String? origin;
  final String? transaction;
  final String? charge;

  @override
  State<CrossCurrencyEvidencePage> createState() =>
      _CrossCurrencyEvidencePageState();
}

class _CrossCurrencyEvidencePageState extends State<CrossCurrencyEvidencePage> {
  late Future<_Review> _review = _load();
  ReceiptMatch? _selected;
  String? _notice;
  bool _sending = false;

  Map<String, Object?> get _key => {
    'origin': widget.origin,
    'transactionId': widget.transaction,
    'receiptMatch': true,
  };

  _PendingMatch _decode(String raw) {
    final value = jsonDecode(raw) as Map;
    return (id: value['id'] as String, payload: value['payload'] as String);
  }

  Future<_Review> _load() async {
    if (widget.approve != null) {
      final raw = await AndroidOutbox.channel.invokeMethod<String>(
        'categoryPending',
        _key,
      );
      if (raw != null) return (detail: null, pending: _decode(raw));
    }
    return (detail: await widget.load(), pending: null);
  }

  Future<void> _submit({
    ReceiptMatch? selection,
    String? revision,
    _PendingMatch? pending,
  }) async {
    if (_sending || widget.approve == null) return;
    setState(() {
      _sending = true;
      _notice = null;
    });
    var decision = pending;
    Future<void> clear(_PendingMatch saved) => AndroidOutbox.channel
        .invokeMethod<void>('categoryClear', {..._key, 'decisionId': saved.id});
    try {
      if (decision == null && selection?.details != null) {
        final raw = await AndroidOutbox.channel.invokeMethod<String>(
          'categoryStage',
          {
            ..._key,
            'payload': jsonEncode({
              'approved': true,
              'transaction_id': widget.transaction,
              'receipt_evidence_id': selection!.receipt,
              'debit_evidence_id': selection.debit,
              'expected_revision': revision,
            }),
          },
        );
        decision = _decode(raw!);
      }
      if (decision == null) return;
      final observation = await widget.approve!(decision.id, decision.payload);
      await clear(decision);
      if (!mounted) return;
      setState(() {
        _review = Future.value((
          detail: (
            observation: observation,
            revision: decision!.id,
            candidates: const <ReceiptMatch>[],
          ),
          pending: null,
        ));
      });
    } on Exception catch (error) {
      if (!mounted) return;
      var rejected =
          error is CrossCurrencyReadError &&
          (error.status == 409 ||
              error.status == 400 ||
              (error.status == 404 &&
                  error.code?.startsWith('cross_currency_') == true));
      if (rejected && decision != null) {
        try {
          await clear(decision);
        } on Exception {
          rejected = false;
        }
      }
      if (!mounted) return;
      setState(() {
        _selected = null;
        _notice = rejected
            ? 'The match changed. Review the current candidates again.'
            : decision == null
            ? 'Could not save the approval.'
            : 'Approval saved on this phone. Retry when the desktop is available.';
        _review = _load();
      });
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Receipt and exchange rate')),
    body: FutureBuilder<_Review>(
      future: _review,
      builder: (context, snapshot) {
        final loading =
            _sending || snapshot.connectionState != ConnectionState.done;
        final error = snapshot.error;
        final detail = snapshot.data?.detail;
        final observation = detail?.observation;
        final pending = snapshot.data?.pending;
        final candidates = detail?.candidates ?? const <ReceiptMatch>[];
        final incomplete = candidates.any(
          (candidate) => candidate.details == null,
        );
        final reviewable = incomplete
            ? const <ReceiptMatch>[]
            : candidates
                  .where(
                    (candidate) =>
                        candidates
                            .where(
                              (other) => other.details == candidate.details,
                            )
                            .length ==
                        1,
                  )
                  .toList();
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              widget.merchant,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            if (_notice case final notice?) Text(notice),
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
                  onPressed: () => setState(() {
                    _review = _load();
                  }),
                  child: const Text('Retry'),
                ),
            ] else if (pending != null)
              FilledButton(
                onPressed: () => _submit(pending: pending),
                child: const Text('Retry saved approval'),
              )
            else if (observation != null)
              _ObservationDetails(observation: observation)
            else if (detail != null && detail.candidates.isNotEmpty) ...[
              if (widget.charge case final charge?)
                Text('Posted card charge · $charge'),
              if (incomplete)
                const Text(
                  'Some candidate receipts need more detail from the desktop before you can approve them.',
                )
              else if (reviewable.length < candidates.length)
                const Text(
                  'Some receipts have identical details. Review the original evidence before linking them.',
                ),
              for (final candidate in candidates)
                if (candidate.details case final receipt?)
                  ListTile(
                    selected: candidate == _selected,
                    title: Text(receipt.merchant ?? 'Receipt'),
                    subtitle: Text(
                      [
                        formatEvidenceAmount(receipt.amount),
                        if (receipt.date case final date?)
                          MaterialLocalizations.of(
                            context,
                          ).formatMediumDate(date),
                        if (candidate.reason == 'strong_reference')
                          'Matching payment reference'
                        else
                          'Needs review',
                      ].join(' · '),
                    ),
                    trailing: Icon(
                      candidate == _selected
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                    ),
                    onTap: reviewable.contains(candidate)
                        ? () => setState(() => _selected = candidate)
                        : null,
                  ),
              if (widget.approve != null && reviewable.isNotEmpty)
                FilledButton(
                  onPressed: _selected == null
                      ? null
                      : () => _submit(
                          selection: _selected,
                          revision: detail.revision,
                        ),
                  child: const Text('Approve receipt link'),
                ),
            ] else
              const Text(
                'There is no linked foreign-currency receipt for this transaction.',
              ),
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
