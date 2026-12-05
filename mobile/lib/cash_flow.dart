import 'ledger.dart';

enum CashFlowKind { expense, income, refund, transfer }

class CashFlowRecord {
  CashFlowRecord.fromMap(Map<Object?, Object?> source)
    : eventId = _uuid(source, 'event_id'),
      transactionId = _uuid(source, 'transaction_id'),
      kind = _kind(source['kind']),
      label = _string(source, 'label'),
      occurredAt = _instant(source['occurred_at']),
      currency = _string(source, 'currency'),
      amount = _amount(source['amount_minor']),
      data = Map<String, Object?>.from(source) {
    if (source['time_zone'] != ledgerTimeZone ||
        source['status'] != 'confirmed' ||
        !RegExp(r'^[A-Z]{3}$').hasMatch(currency)) {
      throw const FormatException('Invalid cash flow record');
    }
    switch (kind) {
      case CashFlowKind.income:
        _uuid(source, 'income_source_id');
      case CashFlowKind.refund:
        _uuid(source, 'refund_of_transaction_id');
      case CashFlowKind.transfer:
        _uuid(source, 'transfer_id');
      case CashFlowKind.expense:
        _string(source, 'category_id');
    }
  }

  final String eventId;
  final String transactionId;
  final CashFlowKind kind;
  final String label;
  final DateTime occurredAt;
  final String currency;
  final int amount;
  final Map<String, Object?> data;

  String? get incomeSourceId => data['income_source_id'] as String?;

  static CashFlowKind _kind(Object? value) => switch (value) {
    'expense' => CashFlowKind.expense,
    'income' => CashFlowKind.income,
    'refund' => CashFlowKind.refund,
    'transfer' => CashFlowKind.transfer,
    _ => throw const FormatException('Invalid cash flow transaction kind'),
  };

  static DateTime _instant(Object? value) {
    final date = value is String ? DateTime.tryParse(value) : null;
    if (date == null || !date.isUtc) {
      throw const FormatException('Invalid cash flow date');
    }
    return date;
  }

  static int _amount(Object? value) {
    if (value is! int || value <= 0) {
      throw const FormatException('Invalid cash flow amount');
    }
    return value;
  }

  static String _string(Map<Object?, Object?> source, String key) {
    final value = source[key];
    if (value is! String || value.trim().isEmpty) {
      throw FormatException('Invalid cash flow field $key');
    }
    return value;
  }

  static String _uuid(Map<Object?, Object?> source, String key) {
    final value = _string(source, key);
    if (!ledgerUuid.hasMatch(value)) {
      throw FormatException('Invalid cash flow identity $key');
    }
    return value;
  }
}

typedef CashFlowTotals = ({int moneyIn, int moneyOut, int queued, int blocked});

class CashFlowSummary {
  CashFlowSummary(
    Iterable<CashFlowRecord> records,
    Iterable<LedgerEntry> local,
    SpendingRange range,
  ) : entries =
          records.where((entry) => range.contains(entry.occurredAt)).toList()
            ..sort((a, b) => b.occurredAt.compareTo(a.occurredAt)) {
    final synced = records.map((entry) => entry.eventId).toSet();
    for (final entry in entries) {
      if (entry.kind == CashFlowKind.income) {
        final source = entry.incomeSourceId!;
        final amounts = incomeBySource.putIfAbsent(entry.currency, () => {});
        amounts.update(
          source,
          (total) => total + entry.amount,
          ifAbsent: () => entry.amount,
        );
      }
      final current = totals[entry.currency] ?? _zero;
      totals[entry.currency] = (
        moneyIn:
            current.moneyIn +
            (entry.kind == CashFlowKind.income ? entry.amount : 0),
        moneyOut:
            current.moneyOut +
            switch (entry.kind) {
              CashFlowKind.expense => entry.amount,
              CashFlowKind.refund => -entry.amount,
              CashFlowKind.income || CashFlowKind.transfer => 0,
            },
        queued: current.queued,
        blocked: current.blocked,
      );
    }
    for (final entry in local) {
      if (!range.contains(entry.occurredAt) || synced.contains(entry.eventId)) {
        continue;
      }
      final current = totals[entry.currency] ?? _zero;
      switch (entry.status) {
        case 'queued':
          totals[entry.currency] = (
            moneyIn: current.moneyIn,
            moneyOut: current.moneyOut,
            queued: current.queued + entry.amountMinor,
            blocked: current.blocked,
          );
        case 'blocked':
          totals[entry.currency] = (
            moneyIn: current.moneyIn,
            moneyOut: current.moneyOut,
            queued: current.queued,
            blocked: current.blocked + entry.amountMinor,
          );
      }
    }
  }

  static const CashFlowTotals _zero = (
    moneyIn: 0,
    moneyOut: 0,
    queued: 0,
    blocked: 0,
  );
  final List<CashFlowRecord> entries;
  final Map<String, CashFlowTotals> totals = {};
  final Map<String, Map<String, int>> incomeBySource = {};
}
