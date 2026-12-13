import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'bank_alert_api.dart';
import 'ledger.dart';
import 'sync.dart' show AndroidOutbox;

const _debit = '42000000-0000-4000-8000-000000000002';
const _authorization = '42000000-0000-4000-8000-000000000003';
const _posting = '42000000-0000-4000-8000-000000000001';
const _merchant = 'Synthetic Stream';
const _occurred = '2026-12-05T22:30:00Z';
typedef _Pending = ({String id, Map<String, Object?> body});

bool canConfirmSyntheticPosting(CardPostingReview review) =>
    review.status == 'ready_for_review' &&
    review.revision != null &&
    review.transaction == null &&
    review.duplicates.isEmpty &&
    review.postings.length == 1 &&
    review.postings.single == _posting;

class CardPostingReviewPage extends StatefulWidget {
  const CardPostingReviewPage({
    super.key,
    required this.endpoint,
    required this.token,
  });

  final Uri endpoint;
  final String token;

  @override
  State<CardPostingReviewPage> createState() => _CardPostingReviewPageState();
}

class _CardPostingReviewPageState extends State<CardPostingReviewPage> {
  late final _api = BankAlertApi(widget.endpoint, widget.token, debug: true);
  final _channel = AndroidOutbox.channel;
  CardPostingReview? _review;
  List<LedgerEntry> _expenses = const [];
  String? _selected;
  String? _message;
  _Pending? _pending;
  bool _busy = false;
  bool get _allowed => kDebugMode && widget.endpoint.host == '127.0.0.1';

  Map<String, Object> get _key => {
    'origin': widget.endpoint.origin,
    'transactionId': _debit,
    'cardPosting': true,
  };

  @override
  void initState() {
    super.initState();
    if (_allowed) {
      _run(() async {
        final saved = await _channel.invokeMethod<String>(
          'categoryPending',
          _key,
        );
        if (saved != null) {
          _pending = _decode(saved);
        } else {
          await _reload();
        }
      });
    }
  }

  _Pending _decode(String raw) {
    final entry = jsonDecode(raw) as Map;
    return (
      id: entry['id'] as String,
      body: Map<String, Object?>.from(
        jsonDecode(entry['payload'] as String) as Map,
      ),
    );
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy || !_allowed) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } on Exception catch (error) {
      _message = error is BankAlertError
          ? error.message
          : 'Could not complete card posting review. Try again.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reload() async {
    _review = null;
    _selected = null;
    _review = await _api.loadCardPosting(_debit);
    if (canConfirmSyntheticPosting(_review!)) {
      final rows = await const AndroidOutbox().ledgerForDesktop(
        widget.endpoint.origin,
      );
      final day = cairoDay(DateTime.parse(_occurred));
      _expenses = rows
          .where(
            (row) =>
                row.status == 'confirmed' &&
                row.transactionId != null &&
                row.amountMinor == 50000 &&
                row.currency == 'EGP' &&
                row.merchant.trim().toLowerCase() == _merchant.toLowerCase() &&
                cairoDay(row.occurredAt) == day,
          )
          .toList();
    }
  }

  Future<void> _submitEvidence(bool posted) => _run(() async {
    await _api.submitCardEvidence(posted ? _posting : _authorization, {
      'schema_version': 2,
      'source_id': '43000000-0000-4000-8000-000000000002',
      'account_id': '43000000-0000-4000-8000-000000000001',
      'provider': 'nbe',
      'channel': 'sms',
      'debit_id': _debit,
      'stage': posted ? 'posted' : 'authorized',
      'currency': 'EGP',
      'amount_minor': posted ? 50000 : 49800,
      'merchant': _merchant,
      'occurred_at': _occurred,
      'posted_on': posted ? '2026-12-07' : null,
      'reference': posted
          ? {
              'namespace': 'synthetic-stream-issuer',
              'token': 'synthetic-equality-token-1',
            }
          : null,
      'fee': null,
    });
    await _reload();
  });

  Future<void> _confirm() async {
    final choice = _selected;
    final review = _review;
    if (_busy ||
        choice == null ||
        _expenses.length != 1 ||
        review == null ||
        !canConfirmSyntheticPosting(review)) {
      return;
    }
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Confirm the final posting?'),
        content: const Text(
          'Attach the EGP 500.00 posting to the existing Synthetic Stream expense.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirm posting'),
          ),
        ],
      ),
    );
    if (!mounted ||
        accepted != true ||
        _review != review ||
        _selected != choice) {
      return;
    }
    await _run(() async {
      final raw = await _channel.invokeMethod<String>('categoryStage', {
        ..._key,
        'payload': jsonEncode({
          'action': 'confirm_existing',
          'approved': true,
          'debit_id': _debit,
          'posted_evidence_id': _posting,
          'transaction_id': choice,
          'expected_revision': review.revision,
        }),
      });
      _pending = _decode(raw!);
      await _sendPending();
    });
  }

  Future<void> _sendPending() async {
    final pending = _pending!;
    Future<void> clear() async {
      await _channel.invokeMethod<void>('categoryClear', {
        ..._key,
        'decisionId': pending.id,
      });
      _pending = null;
    }

    try {
      await _api.confirmCardPosting(pending.id, pending.body);
    } on BankAlertError catch (error) {
      if (error.reviewAgain) {
        await clear();
        await _reload();
      }
      rethrow;
    }
    await clear();
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final review = _review;
    final pending = _pending;
    return Scaffold(
      appBar: AppBar(title: const Text('Synthetic card posting')),
      body: !_allowed
          ? const Center(
              child: Text(
                'This test requires a debug app and a loopback desktop.',
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(20),
              children: [
                const Text(_merchant),
                const ListTile(
                  title: Text('Authorization'),
                  subtitle: Text('EGP 498.00 · Pending'),
                ),
                const ListTile(
                  title: Text('Final card posting'),
                  subtitle: Text('EGP 500.00 · December 7, 2026'),
                ),
                if (_message case final message?) Text(message),
                if (_busy) const LinearProgressIndicator(),
                if (pending != null)
                  FilledButton(
                    onPressed: _busy ? null : () => _run(_sendPending),
                    child: const Text('Retry saved confirmation'),
                  )
                else ...[
                  OutlinedButton(
                    onPressed: _busy ? null : () => _submitEvidence(false),
                    child: const Text('Send synthetic authorization'),
                  ),
                  OutlinedButton(
                    onPressed: _busy ? null : () => _submitEvidence(true),
                    child: const Text('Send synthetic final posting'),
                  ),
                  TextButton(
                    onPressed: _busy ? null : () => _run(_reload),
                    child: const Text('Reload posting'),
                  ),
                  if (review?.status == 'confirmed')
                    const Text('Final posting linked to the existing expense.')
                  else if (review?.duplicates.isNotEmpty == true)
                    const Text(
                      'Resolve the potential duplicate on the desktop before confirming.',
                    )
                  else if (review != null && review.postings.isEmpty)
                    const Text('Waiting for the final posting.')
                  else if (review != null &&
                      canConfirmSyntheticPosting(review)) ...[
                    if (_expenses.isEmpty)
                      const Text('Sync a matching confirmed expense first.'),
                    if (_expenses.length > 1)
                      const Text(
                        'More than one expense matches. Resolve the duplicate before confirming.',
                      ),
                    for (final expense in _expenses)
                      ListTile(
                        title: Text(expense.merchant),
                        subtitle: Text(
                          displayAmount(expense.currency, expense.amountMinor),
                        ),
                        selected: _selected == expense.transactionId,
                        trailing: Icon(
                          _selected == expense.transactionId
                              ? Icons.check_circle
                              : Icons.radio_button_unchecked,
                        ),
                        onTap: _busy || _expenses.length != 1
                            ? null
                            : () => setState(
                                () => _selected = expense.transactionId,
                              ),
                      ),
                    if (_expenses.length == 1)
                      FilledButton(
                        onPressed: _busy || _selected == null ? null : _confirm,
                        child: const Text('Review confirmation'),
                      ),
                  ] else if (review != null)
                    const Text('The final posting needs desktop review.'),
                ],
              ],
            ),
    );
  }
}
