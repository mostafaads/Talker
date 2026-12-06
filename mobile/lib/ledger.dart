import 'package:timezone/data/latest.dart' as zone_data;
import 'package:timezone/timezone.dart' as tz;

const ledgerTimeZone = 'Africa/Cairo';
const uncategorized = 'uncategorized';
const categories = {
  'groceries': 'Groceries',
  'dining': 'Dining',
  'transport': 'Transport',
  'bills': 'Bills',
  'shopping': 'Shopping',
  'health': 'Health',
  'entertainment': 'Entertainment',
  'other': 'Other',
  uncategorized: 'Uncategorized',
};

final tz.Location _cairo = (() {
  zone_data.initializeTimeZones();
  return tz.getLocation(ledgerTimeZone);
})();

String categoryLabel(String id) => categories[id] ?? id;
typedef LedgerCategory = ({String fallback, String? node});

String egp(int minor) => _formatAmount('EGP', minor);

String _formatAmount(String currency, int minor) {
  final absolute = minor.abs();
  final whole = (absolute ~/ 100).toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
  final fraction = (absolute % 100).toString().padLeft(2, '0');
  return '$currency ${minor < 0 ? '-' : ''}$whole.$fraction';
}

String displayAmount(String currency, int minor) =>
    currency == 'EGP' || currency == 'USD' || currency == 'EUR'
    ? _formatAmount(currency, minor)
    : '$currency $minor minor units';

DateTime cairoDay(DateTime instant) {
  final local = tz.TZDateTime.from(instant, _cairo);
  return DateTime.utc(local.year, local.month, local.day);
}

int cairoMinuteOfDay(DateTime instant) {
  final local = tz.TZDateTime.from(instant, _cairo);
  return local.hour * 60 + local.minute;
}

DateTime cairoNoon(DateTime day) =>
    tz.TZDateTime(_cairo, day.year, day.month, day.day, 12).toUtc();

enum SpendingPeriod {
  day('Day'),
  week('Week'),
  month('Month'),
  custom('Custom');

  const SpendingPeriod(this.label);
  final String label;
}

class SpendingRange {
  SpendingRange(DateTime first, DateTime last)
    : start = DateTime.utc(first.year, first.month, first.day),
      end = DateTime.utc(last.year, last.month, last.day) {
    if (end.isBefore(start)) throw ArgumentError('Invalid spending date range');
  }

  factory SpendingRange.forPeriod(SpendingPeriod period, DateTime now) {
    final day = cairoDay(now);
    return switch (period) {
      SpendingPeriod.day => SpendingRange(day, day),
      SpendingPeriod.week => SpendingRange(
        day.subtract(Duration(days: day.weekday - DateTime.monday)),
        day.add(Duration(days: DateTime.sunday - day.weekday)),
      ),
      SpendingPeriod.month => SpendingRange(
        DateTime.utc(day.year, day.month),
        DateTime.utc(day.year, day.month + 1, 0),
      ),
      SpendingPeriod.custom => throw ArgumentError('Select a custom range'),
    };
  }

  final DateTime start;
  final DateTime end;

  bool contains(DateTime instant) {
    final day = cairoDay(instant);
    return !day.isBefore(start) && !day.isAfter(end);
  }
}

class LedgerEntry {
  const LedgerEntry({
    required this.eventId,
    this.transactionId,
    required this.occurredAt,
    required this.timeZone,
    required this.merchant,
    required this.amountMinor,
    required this.currency,
    required this.categoryId,
    this.categoryNodeId,
    required this.source,
    required this.status,
  });

  factory LedgerEntry.fromMap(Map<Object?, Object?> value) {
    String read(String key) {
      final item = value[key];
      if (item is String && item.isNotEmpty) return item;
      throw FormatException('Invalid ledger field $key');
    }

    final rawDate = read('occurred_at');
    final date = DateTime.tryParse(rawDate);
    final amount = value['amount_minor'];
    final transactionId = value['transaction_id'];
    final categoryNode = value['category_node_id'];
    if (date == null ||
        !date.isUtc ||
        amount is! int ||
        (transactionId != null && transactionId is! String) ||
        (categoryNode != null &&
            (categoryNode is! String || !ledgerUuid.hasMatch(categoryNode)))) {
      throw const FormatException('Invalid ledger entry');
    }
    final entry = LedgerEntry(
      eventId: read('event_id'),
      transactionId: transactionId as String?,
      occurredAt: date,
      timeZone: read('time_zone'),
      merchant: read('merchant'),
      amountMinor: amount,
      currency: read('currency'),
      categoryId: read('category_id'),
      categoryNodeId: categoryNode as String?,
      source: read('source'),
      status: read('status'),
    );
    if (!ledgerUuid.hasMatch(entry.eventId) ||
        (entry.transactionId != null &&
            !ledgerUuid.hasMatch(entry.transactionId!)) ||
        !RegExp(r'^[A-Z]{3}$').hasMatch(entry.currency)) {
      throw const FormatException('Invalid ledger identity or currency');
    }
    return entry;
  }

  final String eventId;
  final String? transactionId;
  final DateTime occurredAt;
  final String timeZone;
  final String merchant;
  final int amountMinor;
  final String currency;
  final String categoryId;
  final String? categoryNodeId;
  final String source;
  final String status;

  Map<String, Object?> toMap() => {
    'event_id': eventId,
    'transaction_id': transactionId,
    'occurred_at': occurredAt.toIso8601String(),
    'time_zone': timeZone,
    'merchant': merchant,
    'amount_minor': amountMinor,
    'currency': currency,
    'category_id': categoryId,
    if (categoryNodeId != null) 'category_node_id': categoryNodeId,
    'source': source,
    'status': status,
  };
}

final ledgerUuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

class SpendingSummary {
  SpendingSummary(Iterable<LedgerEntry> entries, SpendingRange range)
    : entries =
          entries.where((entry) => range.contains(entry.occurredAt)).toList()
            ..sort((a, b) => b.occurredAt.compareTo(a.occurredAt)) {
    for (final entry in this.entries) {
      if (!const {'confirmed', 'queued', 'blocked'}.contains(entry.status)) {
        continue;
      }
      final currency = byCurrency.putIfAbsent(
        entry.currency,
        SpendingLocalCurrency.new,
      );
      switch (entry.status) {
        case 'confirmed':
          currency.confirmed += entry.amountMinor;
          currency.byCategory.update(
            entry.categoryId,
            (amount) => amount + entry.amountMinor,
            ifAbsent: () => entry.amountMinor,
          );
        case 'queued':
          currency.queued += entry.amountMinor;
          currency.queuedByCategory.update(
            entry.categoryId,
            (amount) => amount + entry.amountMinor,
            ifAbsent: () => entry.amountMinor,
          );
        case 'blocked':
          currency.blocked += entry.amountMinor;
      }
    }
  }

  final List<LedgerEntry> entries;
  final Map<String, SpendingLocalCurrency> byCurrency = {};
  int get confirmed => byCurrency['EGP']?.confirmed ?? 0;
  int get queued => byCurrency['EGP']?.queued ?? 0;
  int get blocked => byCurrency['EGP']?.blocked ?? 0;
  Map<String, int> get byCategory => byCurrency['EGP']?.byCategory ?? const {};
  Map<String, int> get queuedByCategory =>
      byCurrency['EGP']?.queuedByCategory ?? const {};
}

class SpendingLocalCurrency {
  int confirmed = 0;
  int queued = 0;
  int blocked = 0;
  final Map<String, int> byCategory = {};
  final Map<String, int> queuedByCategory = {};
}
