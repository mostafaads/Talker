import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'bank_alert_api.dart';
import 'card_posting_review_page.dart';
import 'ledger.dart';
import 'sync.dart' show AndroidOutbox;

class BankAlertReviewPage extends StatefulWidget {
  const BankAlertReviewPage({
    super.key,
    required this.endpoint,
    required this.token,
  });

  final Uri? endpoint;
  final String token;

  @override
  State<BankAlertReviewPage> createState() => _BankAlertReviewPageState();
}

class _BankAlertReviewPageState extends State<BankAlertReviewPage> {
  static const _channel = AndroidOutbox.channel;
  static const _fixtureDay = '2026-10-22';
  static const _fixtureTime = '2026-10-22T10:00:00Z';
  List<LedgerEntry> _expenses = const [];
  final _sources = <Map<String, dynamic>>[];
  final _alerts = <Map<String, dynamic>>[];
  Map<String, dynamic>? _selected;
  BankAlertState? _remote;
  String? _message;
  bool _busy = false;

  String get _origin => widget.endpoint!.origin;

  @override
  void initState() {
    super.initState();
    _perform(() async {
      if (widget.endpoint == null) return;
      final data =
          await _channel.invokeListMethod<String>('bankList', {
            'origin': _origin,
          }) ??
          [];
      _expenses = await const AndroidOutbox().ledgerForDesktop(_origin);
      for (final item in data) {
        final row = jsonDecode(item) as Map<String, dynamic>;
        if (row.containsKey('provider')) {
          _sources.add(row);
        } else {
          _alerts.add(row);
        }
      }
    });
  }

  Future<void> _perform(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } on BankAlertError catch (error) {
      _message = error.message;
    } on Exception {
      _message = 'Could not complete bank alert review. Try again.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String> _id() async =>
      (await _channel.invokeMethod<String>('bankId'))!;

  Future<void> _save(Map<String, dynamic> row) => _channel.invokeMethod<void>(
    'bankSave',
    {'origin': _origin, 'id': row['id'], 'row': jsonEncode(row)},
  );

  BankAlertApi _api() =>
      BankAlertApi(widget.endpoint!, widget.token, debug: kDebugMode);

  Future<void> _requestSource(String provider) => _perform(() async {
    final source = <String, dynamic>{
      'id': await _id(),
      'provider': provider,
      'status': 'queued',
    };
    await _save(source);
    _sources.add(source);
    await _refreshSource(source);
  });

  Future<void> _refreshSource(Map<String, dynamic> source) async {
    final api = _api();
    final id = source['id'] as String;
    final provider = source['provider'] as String;
    if (source['status'] == 'queued') {
      await api.requestEnrollment(id, provider);
    }
    final remote = await api.loadEnrollment(id, provider);
    final updated = {
      ...source,
      'status': remote.status,
      'source_id': remote.sourceId,
      'account_id': remote.accountId,
    };
    await _save(updated);
    source.addAll(updated);
  }

  Future<void> _addManaged(
    Map<String, dynamic> source,
    String kind,
  ) => _perform(() async {
    await _refreshSource(source);
    if (source['status'] != 'active') {
      _message = 'This source needs desktop approval before it can be used.';
      return;
    }
    final purchase = kind == 'purchase';
    final candidate = {
      'schema_version': 1,
      'source_id': source['source_id'],
      'account_id': source['account_id'],
      'provider': source['provider'],
      'channel': 'sms',
      'kind': const {'in', 'out'}.contains(kind) ? 'transfer_leg' : kind,
      'currency': 'EGP',
      'amount_minor': switch (kind) {
        'purchase' || 'reversal' => 29700,
        'refund' => 5000,
        _ => 3000,
      },
      'merchant': purchase
          ? 'post talabat.com'
          : 'Synthetic ${_kindLabel(kind).toLowerCase()}',
      'occurred_on': _fixtureDay,
      'transfer_direction': const {'in', 'out'}.contains(kind) ? kind : null,
    };
    final row = <String, dynamic>{
      'id': await _id(),
      'status': 'pending',
      'candidate': candidate,
    };
    await _save(row);
    _alerts.add(row);
  });

  Future<void> _add(bool purchase) => _perform(() async {
    final row = <String, dynamic>{
      'id': await _id(),
      'status': 'pending',
      'candidate': {
        'schema_version': 1,
        'source_id': purchase
            ? '11111111-1111-4111-8111-111111111111'
            : '66666666-6666-4666-8666-666666666666',
        'account_id': purchase
            ? '22222222-2222-4222-8222-222222222222'
            : '77777777-7777-4777-8777-777777777777',
        'provider': purchase ? 'valu' : 'nbe',
        'channel': 'sms',
        'kind': purchase ? 'purchase' : 'declined',
        'currency': 'EGP',
        'amount_minor': purchase ? 29700 : 4200,
        'merchant': purchase
            ? 'post talabat.com'
            : 'Synthetic declined merchant',
        'occurred_on': _fixtureDay,
        'transfer_direction': null,
      },
    };
    await _save(row);
    _alerts.add(row);
  });

  Future<void> _read(Map<String, dynamic> row) async {
    final api = _api();
    final id = row['id'] as String;
    await api.submit(id, row['candidate'] as Map);
    final remote = await api.load(id);
    if (row['decision'] == null && remote.status != row['status']) {
      await _update(row, {'status': remote.status});
    }
    _remote = remote;
  }

  Future<void> _decide(Map<String, dynamic> row, [String? target]) =>
      _perform(() async {
        if (row['decision'] == null) {
          final pending = {
            'id': await _id(),
            'body': {
              'evidence_id': row['id'],
              'action': target == null ? 'dismiss' : 'link_existing',
              if (target != null) 'transaction_id': target,
            },
          };
          await _save({...row, 'decision': pending});
          row['decision'] = pending;
        }
        final pending = row['decision'] as Map;
        try {
          final api = _api();
          await api.submit(row['id'] as String, row['candidate'] as Map);
          final status = await api.decide(
            pending['id'] as String,
            pending['body'] as Map,
          );
          await _save({...row, 'status': status, 'decision': null});
          row['status'] = status;
          row.remove('decision');
          _remote = null;
        } on BankAlertError catch (error) {
          if (error.reviewAgain) {
            await _save({...row, 'decision': null});
            row.remove('decision');
            _remote = null;
            await _read(row);
          }
          rethrow;
        }
      });

  Future<void> _update(
    Map<String, dynamic> row,
    Map<String, dynamic> changes,
  ) async {
    await _save({...row, ...changes});
    row.addAll(changes);
  }

  bool _isCreditReserved(Map<String, dynamic> row) => _alerts.any(
    (alert) =>
        alert['paired_credit'] == row['id'] ||
        alert['reconciliation']?['body']['credit_evidence_id'] == row['id'],
  );

  String _status(Map<String, dynamic> row) =>
      _alerts.any((alert) => alert['paired_credit'] == row['id'])
      ? 'linked'
      : row['status'] as String;

  bool _unsupportedTransfer(Map candidate) =>
      candidate['kind'] == 'transfer_leg' && candidate['provider'] != 'nbe';

  bool _unsupportedTransferPair(Map<String, dynamic> row) {
    final creditId = row['reconciliation']?['body']['credit_evidence_id'];
    return creditId != null &&
        _alerts.any(
          (alert) =>
              alert['id'] == creditId &&
              _unsupportedTransfer(alert['candidate'] as Map),
        );
  }

  Iterable<Map<String, dynamic>> _transferCredits(Map<String, dynamic> row) {
    final debit = row['candidate'] as Map;
    return _alerts.where((alert) {
      final credit = alert['candidate'] as Map;
      return _status(alert) == 'pending' &&
          !_isCreditReserved(alert) &&
          alert['decision'] == null &&
          !_unsupportedTransfer(credit) &&
          credit['transfer_direction'] == 'in' &&
          credit['amount_minor'] == debit['amount_minor'] &&
          credit['currency'] == debit['currency'] &&
          credit['occurred_on'] == debit['occurred_on'] &&
          credit['account_id'] != debit['account_id'];
    });
  }

  Future<void> _confirm(
    Map<String, dynamic> row, {
    LedgerEntry? expense,
    Map<String, dynamic>? credit,
  }) async {
    final action = credit != null
        ? 'confirm_transfer'
        : row['candidate']['kind'] == 'refund'
        ? 'confirm_refund'
        : 'confirm_reversal';
    final label = switch (action) {
      'confirm_refund' => 'Confirm refund',
      'confirm_reversal' => 'Confirm reversal',
      _ => 'Confirm transfer',
    };
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(label),
        content: Text(
          '${_title(row)} on $_fixtureDay at 10:00 UTC. '
          '${expense == null ? 'Pair it with the incoming alert from ${_provider(credit!['candidate']['provider'] as String)}.' : 'Apply it to ${expense.merchant}.'}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(label),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _perform(() async {
      final pending = {
        'id': await _id(),
        'body': {
          'action': action,
          'occurred_at': _fixtureTime,
          if (credit == null) ...{
            'evidence_id': row['id'],
            'original_transaction_id': expense!.transactionId,
          } else ...{
            'debit_evidence_id': row['id'],
            'credit_evidence_id': credit['id'],
          },
        },
      };
      await _update(row, {'reconciliation': pending});
      await _sendReconciliation(row);
    });
  }

  Future<void> _sendReconciliation(Map<String, dynamic> row) async {
    final pending = row['reconciliation'] as Map;
    final body = pending['body'] as Map;
    final creditId = body['credit_evidence_id'];
    final api = _api();
    try {
      await api.submit(row['id'] as String, row['candidate'] as Map);
      if (creditId != null) {
        final credit = _alerts.firstWhere((alert) => alert['id'] == creditId);
        await api.submit(credit['id'] as String, credit['candidate'] as Map);
      }
      await api.reconcile(pending['id'] as String, body);
      await _update(row, {
        'status': 'linked',
        'paired_credit': creditId,
        'reconciliation': null,
      });
      _remote = null;
    } on BankAlertError catch (error) {
      if (error.reviewAgain) {
        final remote = await api.load(row['id'] as String);
        await _update(row, {'status': remote.status, 'reconciliation': null});
        _remote = remote;
      }
      rethrow;
    }
  }

  String _provider(String provider) => provider == 'nbe' ? 'NBE' : 'valU';

  String _kindLabel(String kind) => switch (kind) {
    'in' => 'Incoming transfer',
    'out' => 'Outgoing transfer',
    'refund' => 'Refund',
    'reversal' => 'Reversal',
    _ => 'Purchase',
  };

  Widget _sourceTile(Map<String, dynamic> source) {
    final id = source['id'] as String;
    final status = source['status'];
    return ExpansionTile(
      key: ValueKey(id),
      title: Text(_provider(source['provider'] as String)),
      subtitle: Text(switch (status) {
        'queued' => 'Request saved on this phone',
        'active' => 'Approved',
        'revoked' => 'Revoked on the desktop',
        _ => 'Waiting for desktop approval',
      }),
      children: [
        SelectableText(id),
        TextButton(
          onPressed: _busy
              ? null
              : () => _perform(() => _refreshSource(source)),
          child: Text(
            status == 'queued' ? 'Send approval request' : 'Check approval',
          ),
        ),
        if (status == 'active')
          for (final kind in [
            'purchase',
            'refund',
            'reversal',
            if (source['provider'] == 'nbe') ...['out', 'in'],
          ])
            TextButton(
              onPressed: _busy ? null : () => _addManaged(source, kind),
              child: Text('Add ${_kindLabel(kind).toLowerCase()}'),
            ),
      ],
    );
  }

  String _title(Map<String, dynamic> row) =>
      (row['candidate']['merchant'] as String?) ?? 'Synthetic alert';

  void _select(Map<String, dynamic>? row) => setState(() {
    _selected = row;
    _remote = null;
    _message = null;
  });

  @override
  Widget build(BuildContext context) {
    final row = _selected;
    final remote = _remote;
    final candidate = row?['candidate'] as Map?;
    final kind = candidate?['kind'];
    final status = row == null ? null : _status(row);
    final reserved = row != null && _isCreditReserved(row);
    final matches = remote == null
        ? const <LedgerEntry>[]
        : _expenses
              .where(
                (entry) =>
                    entry.status == 'confirmed' &&
                    remote.matches.contains(entry.transactionId),
              )
              .toList();
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Synthetic bank alerts'),
          actions: [
            if (kDebugMode && widget.endpoint?.host == '127.0.0.1')
              IconButton(
                tooltip: 'Synthetic card posting',
                icon: const Icon(Icons.credit_card_outlined),
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => CardPostingReviewPage(
                      endpoint: widget.endpoint!,
                      token: widget.token,
                    ),
                  ),
                ),
              ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (widget.endpoint == null)
              const Text('Set the desktop URL in Sync.')
            else if (row == null) ...[
              TextButton(
                onPressed: _busy ? null : () => _add(true),
                child: const Text('Add synthetic purchase'),
              ),
              TextButton(
                onPressed: _busy ? null : () => _add(false),
                child: const Text('Add synthetic decline'),
              ),
              for (final alert in _alerts)
                ListTile(
                  title: Text(_title(alert)),
                  subtitle: Text(
                    '${_provider(alert['candidate']['provider'] as String)} · ${_status(alert)}',
                  ),
                  onTap: _busy ? null : () => _select(alert),
                ),
              const Divider(),
              Text(
                'Bank sources',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const Text(
                'Request a source here, then approve its request ID on the desktop.',
              ),
              for (final source in _sources) _sourceTile(source),
              for (final provider in const ['nbe', 'valu'])
                TextButton(
                  onPressed: _busy ? null : () => _requestSource(provider),
                  child: Text('Request ${_provider(provider)} source'),
                ),
            ] else ...[
              TextButton(
                onPressed: _busy ? null : () => _select(null),
                child: const Text('All bank alerts'),
              ),
              Text(_title(row), style: Theme.of(context).textTheme.titleLarge),
              Text(
                displayAmount(
                  row['candidate']['currency'] as String,
                  row['candidate']['amount_minor'] as int,
                ),
              ),
              Text(switch (status) {
                'linked' when kind == 'purchase' =>
                  'Linked to an existing expense.',
                'linked' => 'Recorded in the ledger.',
                'dismissed' => 'Alert dismissed.',
                _ when reserved =>
                  'Paired with a queued transfer. Retry from the outgoing alert.',
                _ => 'Awaiting review.',
              }),
              if (_unsupportedTransfer(candidate!))
                const Text(
                  'Synthetic transfers require an approved NBE source.',
                )
              else if (_unsupportedTransferPair(row))
                FilledButton(
                  onPressed: _busy
                      ? null
                      : () => _perform(
                          () => _update(row, {'reconciliation': null}),
                        ),
                  child: const Text('Choose another incoming alert'),
                )
              else if (row['reconciliation'] != null)
                FilledButton(
                  onPressed: _busy
                      ? null
                      : () => _perform(() => _sendReconciliation(row)),
                  child: const Text('Retry reconciliation'),
                )
              else if (row['decision'] != null)
                FilledButton(
                  onPressed: _busy ? null : () => _decide(row),
                  child: const Text('Retry bank alert decision'),
                )
              else if (status == 'pending' && !reserved) ...[
                FilledButton(
                  onPressed: _busy ? null : () => _perform(() => _read(row)),
                  child: const Text('Submit and check matches'),
                ),
                if (kind == 'refund' || kind == 'reversal') ...[
                  const Text(
                    'Choose the original expense already linked to a purchase alert.',
                  ),
                  for (final expense in _expenses.where(
                    (entry) =>
                        entry.status == 'confirmed' &&
                        entry.transactionId != null &&
                        entry.currency == candidate['currency'] &&
                        (kind == 'reversal'
                            ? entry.amountMinor == candidate['amount_minor']
                            : entry.amountMinor >=
                                  (candidate['amount_minor'] as int)) &&
                        !entry.occurredAt.isAfter(DateTime.parse(_fixtureTime)),
                  ))
                    OutlinedButton(
                      onPressed: _busy
                          ? null
                          : () => _confirm(row, expense: expense),
                      child: Text(
                        '${expense.merchant} · ${displayAmount(expense.currency, expense.amountMinor)}',
                      ),
                    ),
                ],
                if (candidate['transfer_direction'] == 'out') ...[
                  const Text(
                    'Choose the matching incoming alert from another approved account.',
                  ),
                  for (final credit in _transferCredits(row))
                    OutlinedButton(
                      onPressed: _busy
                          ? null
                          : () => _confirm(row, credit: credit),
                      child: Text(
                        'Pair with ${_provider(credit['candidate']['provider'] as String)} incoming alert',
                      ),
                    ),
                ],
                if (remote?.status == 'pending') ...[
                  for (final expense in matches)
                    OutlinedButton(
                      onPressed: _busy
                          ? null
                          : () => _decide(row, expense.transactionId!),
                      child: Text('Link to ${expense.merchant}'),
                    ),
                  if (kind == 'purchase' && matches.isEmpty)
                    const Text('No confirmed match in the local ledger.'),
                  TextButton(
                    onPressed: _busy ? null : () => _decide(row),
                    child: const Text('Dismiss alert'),
                  ),
                ],
              ],
            ],
            if (_busy) const Center(child: CircularProgressIndicator()),
            if (_message case final String message) Text(message),
          ],
        ),
      ),
    );
  }
}
