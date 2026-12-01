import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'bank_alert_api.dart';
import 'ledger.dart';
import 'sync.dart' show AndroidOutbox;

class BankAlertReviewPage extends StatefulWidget {
  const BankAlertReviewPage({
    super.key,
    required this.endpoint,
    required this.token,
    required this.expenses,
  });

  final Uri? endpoint;
  final String token;
  final List<LedgerEntry> expenses;

  @override
  State<BankAlertReviewPage> createState() => _BankAlertReviewPageState();
}

class _BankAlertReviewPageState extends State<BankAlertReviewPage> {
  static const _channel = AndroidOutbox.channel;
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
      _alerts.addAll(
        data.map((row) => jsonDecode(row) as Map<String, dynamic>),
      );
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
        'occurred_on': '2026-10-22',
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
      await _save({...row, 'status': remote.status});
      row['status'] = remote.status;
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
    final matches = remote == null
        ? const <LedgerEntry>[]
        : widget.expenses
              .where(
                (entry) =>
                    entry.status == 'confirmed' &&
                    remote.matches.contains(entry.transactionId),
              )
              .toList();
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Synthetic bank alerts')),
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
                  subtitle: Text(alert['status'] as String),
                  onTap: _busy ? null : () => _select(alert),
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
              Text(switch (row['status']) {
                'linked' => 'Linked to an existing expense.',
                'dismissed' => 'Alert dismissed.',
                _ => 'Awaiting review.',
              }),
              if (row['decision'] != null)
                FilledButton(
                  onPressed: _busy ? null : () => _decide(row),
                  child: const Text('Retry bank alert decision'),
                )
              else if (row['status'] == 'pending') ...[
                FilledButton(
                  onPressed: _busy ? null : () => _perform(() => _read(row)),
                  child: const Text('Submit and check matches'),
                ),
                if (remote?.status == 'pending') ...[
                  for (final expense in matches)
                    OutlinedButton(
                      onPressed: _busy
                          ? null
                          : () => _decide(row, expense.transactionId!),
                      child: Text('Link to ${expense.merchant}'),
                    ),
                  if (matches.isEmpty)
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
