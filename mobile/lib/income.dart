import 'dart:convert';

import 'ledger.dart';

class IncomeSource {
  IncomeSource(this.id, this.label);

  factory IncomeSource.fromMap(Map row) {
    final id = row['source_id'];
    final label = row['label'];
    if (id is! String ||
        !ledgerUuid.hasMatch(id) ||
        label is! String ||
        label.trim().isEmpty) {
      throw const FormatException('Invalid income source');
    }
    return IncomeSource(id, label);
  }

  final String id;
  final String label;

  Map<String, String> toMap() => {'source_id': id, 'label': label};
}

class PendingIncome {
  PendingIncome.fromMap(Map row)
    : payload = row['payload'] as String,
      status = row['status'] as String,
      sourceLabel = row['source_label'] as String;

  final String payload;
  final String status;
  final String sourceLabel;

  late final _body = jsonDecode(payload) as Map;
  String get id => _body['event_id'] as String;
  String get sourceId => _body['income_source_id'] as String;
  String get label => _body['label'] as String;
  String get currency => _body['currency'] as String;
  int get amount => _body['amount_minor'] as int;
  DateTime get occurredAt => DateTime.parse(_body['occurred_at'] as String);
}

abstract interface class IncomeStore {
  Future<List<PendingIncome>> pendingIncome(String endpoint);
  Future<void> applyIncomeSources(String endpoint, List<IncomeSource> sources);
  Future<void> markIncome(String endpoint, String eventId, String status);
}
