import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'cash_flow.dart';
import 'income.dart';
import 'ledger.dart';

typedef QueueRow = ({String id, String payload, int attempts});
typedef QueueStatus = ({
  int queued,
  int blocked,
  int bytes,
  int? lastSync,
  String? error,
});

abstract interface class Outbox {
  Future<void> enqueue(String merchant, int amount, String categoryId);
  Future<QueueStatus> status();
  Future<List<QueueRow>> due({bool includeCategorized = true});
  Future<List<LedgerEntry>> ledger();
  Future<String?> ledgerCursor(String endpoint);
  Future<void> applyLedgerPage(
    String endpoint,
    String? cursor,
    List<LedgerEntry> records, {
    bool replace = false,
  });
  Future<void> acknowledge(String id, String transactionId);
  Future<void> fail(String id, int retryAt, String error, bool blocked);
}

abstract interface class CategoryLedgerOutbox implements Outbox {
  Future<List<QueueRow>> dueForDesktop(
    String origin, {
    required bool includeCategorized,
    required bool includeCustom,
  });
  Future<String?> cursorForFeed(String origin, int version);
  Future<void> applyExpensePage(
    String origin,
    int version,
    String? cursor,
    List<LedgerEntry> entries, {
    bool replace = false,
  });
}

class AndroidOutbox implements CategoryLedgerOutbox {
  const AndroidOutbox();

  static const channel = MethodChannel('com.talkerapp.talker/outbox');

  Future<String?> desktopOrigin() =>
      channel.invokeMethod<String>('desktopOrigin');

  Future<void> saveDesktopOrigin(String origin) =>
      channel.invokeMethod<void>('saveDesktopOrigin', {'origin': origin});

  @override
  Future<void> enqueue(String merchant, int amount, String categoryId) =>
      channel.invokeMethod<void>('enqueue', {
        'merchant': merchant,
        'amount': amount,
        'category': categoryId,
      });

  Future<void> enqueueCustom(
    String origin,
    String merchant,
    int amount,
    LedgerCategory category,
  ) => channel.invokeMethod<void>('enqueue', {
    'merchant': merchant,
    'amount': amount,
    'category': category.fallback,
    'node': category.node,
    'destination': origin,
  });

  @override
  Future<QueueStatus> status() async {
    final data = (await channel.invokeMapMethod<String, dynamic>('status'))!;
    return (
      queued: data['queued'] as int,
      blocked: data['blocked'] as int,
      bytes: data['bytes'] as int,
      lastSync: data['lastSync'] as int?,
      error: data['error'] as String?,
    );
  }

  @override
  Future<List<QueueRow>> due({bool includeCategorized = true}) =>
      _due({'includeCategorized': includeCategorized});

  @override
  Future<List<QueueRow>> dueForDesktop(
    String origin, {
    required bool includeCategorized,
    required bool includeCustom,
  }) => _due({
    'includeCategorized': includeCategorized,
    'origin': origin,
    'includeCustom': includeCustom,
  });

  Future<List<QueueRow>> _due(Map<String, Object> arguments) async {
    final rows = (await channel.invokeListMethod<dynamic>('due', arguments))!;
    return [
      for (final row in rows)
        (
          id: row['id'] as String,
          payload: row['payload'] as String,
          attempts: row['attempts'] as int,
        ),
    ];
  }

  @override
  Future<List<LedgerEntry>> ledger() => _ledger();

  Future<List<LedgerEntry>> ledgerForDesktop(String endpoint) =>
      _ledger({'endpoint': endpoint});

  Future<List<LedgerEntry>> _ledger([Map<String, String>? arguments]) async {
    final rows = (await channel.invokeListMethod<Map<Object?, Object?>>(
      'ledger',
      arguments,
    ))!;
    return rows.map(LedgerEntry.fromMap).toList();
  }

  @override
  Future<String?> ledgerCursor(String endpoint) => cursorForFeed(endpoint, 1);

  @override
  Future<String?> cursorForFeed(String origin, int version) =>
      channel.invokeMethod<String>('ledgerCursor', {
        'endpoint': origin,
        'version': version,
      });

  @override
  Future<void> applyLedgerPage(
    String endpoint,
    String? cursor,
    List<LedgerEntry> records, {
    bool replace = false,
  }) => applyExpensePage(endpoint, 1, cursor, records, replace: replace);

  @override
  Future<void> applyExpensePage(
    String origin,
    int version,
    String? cursor,
    List<LedgerEntry> entries, {
    bool replace = false,
  }) => channel.invokeMethod<void>('applyLedgerPage', {
    'endpoint': origin,
    'version': version,
    'cursor': cursor,
    'records': jsonEncode(entries.map((item) => item.toMap()).toList()),
    'replace': replace,
  });

  @override
  Future<void> acknowledge(String id, String transactionId) =>
      channel.invokeMethod<void>('acknowledge', {
        'id': id,
        'transactionId': transactionId,
      });

  @override
  Future<void> fail(String id, int retryAt, String error, bool blocked) =>
      channel.invokeMethod<void>('fail', {
        'id': id,
        'retryAt': retryAt,
        'error': error,
        'blocked': blocked,
      });
}

typedef CashFlowCheckpoint = ({String? cursor, bool complete});
typedef CashFlowStatement = ({List<CashFlowRecord> entries, bool complete});

abstract interface class CashFlowStore {
  Future<CashFlowCheckpoint> checkpoint(String endpoint);
  Future<void> applyPage(
    String endpoint,
    String? cursor,
    List<CashFlowRecord> records, {
    required bool replace,
    required bool complete,
  });
}

class AndroidCashFlow implements CashFlowStore, IncomeStore {
  const AndroidCashFlow({this.onStatementChanged});

  final void Function()? onStatementChanged;

  Future<List<IncomeSource>> incomeSources(String endpoint) async {
    final rows = (await AndroidOutbox.channel.invokeListMethod<Map>(
      'incomeSources',
      {'endpoint': endpoint},
    ))!;
    return rows.map(IncomeSource.fromMap).toList();
  }

  @override
  Future<List<PendingIncome>> pendingIncome(String endpoint) async {
    final rows = (await AndroidOutbox.channel.invokeListMethod<Map>(
      'pendingIncome',
      {'endpoint': endpoint},
    ))!;
    return rows.map(PendingIncome.fromMap).toList();
  }

  @override
  Future<void> applyIncomeSources(
    String endpoint,
    List<IncomeSource> sources,
  ) => AndroidOutbox.channel.invokeMethod<void>('applyIncomeSources', {
    'endpoint': endpoint,
    'payload': jsonEncode(sources.map((source) => source.toMap()).toList()),
  });

  @override
  Future<void> markIncome(String endpoint, String eventId, String status) =>
      AndroidOutbox.channel.invokeMethod<void>('markIncome', {
        'endpoint': endpoint,
        'eventId': eventId,
        'status': status,
      });

  Future<void> stageIncome(
    String endpoint, {
    String? sourceId,
    String? newSource,
    required String label,
    required int amount,
    required String currency,
    required DateTime occurredAt,
  }) async {
    final id = (await AndroidOutbox.channel.invokeMethod<String>('bankId'))!;
    final source =
        sourceId ??
        (await AndroidOutbox.channel.invokeMethod<String>('bankId'))!;
    await AndroidOutbox.channel.invokeMethod<void>('stageIncome', {
      'endpoint': endpoint,
      'newSource': newSource,
      'payload': jsonEncode({
        'event_id': id,
        'type': 'manual_income',
        'occurred_at': occurredAt.toUtc().toIso8601String(),
        'time_zone': ledgerTimeZone,
        'label': label,
        'income_source_id': source,
        'currency': currency,
        'amount_minor': amount,
      }),
    });
  }

  @override
  Future<CashFlowCheckpoint> checkpoint(String endpoint) async {
    final data = (await AndroidOutbox.channel.invokeMapMethod<String, Object?>(
      'cashFlowCheckpoint',
      {'endpoint': endpoint},
    ))!;
    return (
      cursor: data['cursor'] as String?,
      complete: data['complete'] as bool,
    );
  }

  Future<CashFlowStatement> statement(String endpoint) async {
    final data = (await AndroidOutbox.channel.invokeMapMethod<String, Object?>(
      'cashFlowStatement',
      {'endpoint': endpoint},
    ))!;
    return decodeStatement(data);
  }

  static CashFlowStatement decodeStatement(Map<Object?, Object?> data) => (
    entries: (data['records'] as List<Object?>)
        .cast<String>()
        .map((row) => CashFlowRecord.fromMap(jsonDecode(row) as Map))
        .toList(),
    complete: data['complete'] as bool,
  );

  @override
  Future<void> applyPage(
    String endpoint,
    String? cursor,
    List<CashFlowRecord> records, {
    required bool replace,
    required bool complete,
  }) async {
    await AndroidOutbox.channel.invokeMethod<void>('applyCashFlowPage', {
      'endpoint': endpoint,
      'cursor': cursor,
      'records': jsonEncode(records.map((record) => record.data).toList()),
      'replace': replace,
      'complete': complete,
    });
    if (complete) onStatementChanged?.call();
  }
}

int? parseEgp(String input) => parseDecimalAmount(input, maxWholeDigits: 7);

int? parseDecimalAmount(
  String input, {
  required int maxWholeDigits,
  bool allowZero = false,
}) {
  final match = RegExp(
    r'^([0-9]+)(?:\.([0-9]{1,2}))?$',
  ).firstMatch(input.trim());
  if (match == null) return null;
  final whole = match[1]!;
  if (whole.length > maxWholeDigits) return null;
  final amount =
      int.parse(whole) * 100 + int.parse((match[2] ?? '').padRight(2, '0'));
  return amount > 0 || allowZero ? amount : null;
}

Duration retryDelay(int attempts) =>
    Duration(seconds: attempts >= 6 ? 300 : 5 * (1 << attempts));

Uri? desktopEndpoint(String input, {required bool debug}) {
  final uri = Uri.tryParse(input.trim());
  if (uri == null ||
      !uri.hasAuthority ||
      uri.host.isEmpty ||
      uri.authority.contains('@') ||
      uri.hasQuery ||
      uri.hasFragment ||
      (uri.path.isNotEmpty && uri.path != '/')) {
    return null;
  }
  if (uri.scheme == 'https' ||
      (debug && uri.scheme == 'http' && uri.host == '127.0.0.1')) {
    return uri;
  }
  return null;
}

enum _LedgerRead { ready, unsupported, offline, unauthorized }

class DesktopSync {
  DesktopSync(this.outbox, {this.cashFlow, this.income});
  final Outbox outbox;
  final CashFlowStore? cashFlow;
  final IncomeStore? income;
  bool _running = false;

  Future<String> run(Uri endpoint, String token) async {
    if (_running) return 'Sync in progress';
    _running = true;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final health = await _request(client, endpoint.resolve('/health'));
      if (health.status != 200) return 'Desktop unavailable';
      if (token.isEmpty) return 'Desktop reachable. Enter its sync token.';
      final scoped = outbox is CategoryLedgerOutbox
          ? outbox as CategoryLedgerOutbox
          : null;
      final modern = scoped == null
          ? _LedgerRead.unsupported
          : await _pullExpenseFeed(client, endpoint, token, scoped, 3);
      final history = modern == _LedgerRead.unsupported
          ? (scoped == null
                ? await _pullLedger(client, endpoint, token)
                : await _pullExpenseFeed(client, endpoint, token, scoped, 1))
          : modern;
      if (history == _LedgerRead.unauthorized) {
        return 'Desktop rejected the sync token';
      }
      final rows = scoped == null
          ? await outbox.due(includeCategorized: history == _LedgerRead.ready)
          : await scoped.dueForDesktop(
              endpoint.origin,
              includeCategorized: history == _LedgerRead.ready,
              includeCustom: modern == _LedgerRead.ready,
            );
      for (final row in rows) {
        try {
          final stored = jsonDecode(row.payload);
          if (stored is! Map) {
            throw const FormatException('Invalid queued expense');
          }
          final custom = stored.containsKey('category_node_id');
          final response = await _request(
            client,
            endpoint.resolve(custom ? '/v2/events' : '/v1/events'),
            token: token,
            payload: row.payload,
          );
          if (response.status == 401) return 'Desktop rejected the sync token';
          if (custom && response.status == 404) {
            final rejected =
                _desktopError(response.body) == 'category_node_not_found';
            await outbox.fail(
              row.id,
              rejected
                  ? 0
                  : DateTime.now()
                        .add(retryDelay(row.attempts))
                        .millisecondsSinceEpoch,
              rejected
                  ? 'The custom category is unavailable on this desktop'
                  : 'Waiting for a desktop that supports custom categories',
              rejected,
            );
            continue;
          }
          if (response.status == 409 &&
              _desktopError(response.body) == 'relation_not_ready') {
            await _retry(row, reason: 'Waiting for a related record to sync');
            continue;
          }
          if ([400, 409, 413, 415, 422].contains(response.status)) {
            await outbox.fail(row.id, 0, 'Desktop rejected event', true);
            continue;
          }
          final transactionId = _acknowledgedId(response, row.id);
          if (transactionId == null) {
            await _retry(row);
            return 'Desktop did not acknowledge an event';
          }
          await outbox.acknowledge(row.id, transactionId);
        } on FormatException {
          await outbox.fail(row.id, 0, 'Invalid queued expense', true);
        } on IOException {
          await _retry(row);
          return 'Sync interrupted. Changes are saved on this phone.';
        } on TimeoutException {
          await _retry(row);
          return 'Sync timed out. Changes are saved on this phone.';
        }
      }
      if (income case final store?) {
        await _pushIncome(client, endpoint, token, store);
      }
      if (cashFlow case final store?) {
        await _pullCashFlow(client, endpoint, token, store);
      }
      return switch (history) {
        _LedgerRead.ready
            when scoped != null && modern == _LedgerRead.unsupported =>
          'Desktop reachable. Update it to sync custom categories.',
        _LedgerRead.ready => 'Desktop reachable',
        _LedgerRead.unsupported =>
          'Desktop update needed for history and categories',
        _ => 'Desktop history unavailable. Local records are saved.',
      };
    } on IOException {
      return 'Desktop offline or TLS unavailable';
    } on TimeoutException {
      return 'Desktop connection timed out';
    } finally {
      client.close(force: true);
      _running = false;
    }
  }

  Future<void> _pushIncome(
    HttpClient client,
    Uri endpoint,
    String token,
    IncomeStore store,
  ) async {
    final origin = endpoint.origin;
    final sources = await _request(
      client,
      endpoint.resolve('/v1/income-sources'),
      token: token,
      limit: 262144,
    );
    if (sources.status != 200) return;
    final records = jsonDecode(sources.body);
    if (records is! Map || records['records'] is! List) return;
    final known = (records['records'] as List)
        .map((row) => IncomeSource.fromMap(row as Map))
        .toList();
    await store.applyIncomeSources(origin, known);
    final remote = {for (final source in known) source.id: source.label};
    for (final row in await store.pendingIncome(origin)) {
      if (row.status != 'queued') continue;
      final existing = remote[row.sourceId];
      if (existing != null && existing != row.sourceLabel) {
        await store.markIncome(origin, row.id, 'blocked');
        continue;
      }
      if (existing == null) {
        final source = IncomeSource(row.sourceId, row.sourceLabel);
        final result = await _request(
          client,
          endpoint.resolve('/v1/income-sources/${source.id}'),
          token: token,
          method: 'PUT',
          payload: jsonEncode({'label': source.label}),
        );
        if ([400, 409, 422].contains(result.status)) {
          await store.markIncome(origin, row.id, 'blocked');
          continue;
        }
        if (result.status != 201 && result.status != 200) return;
        final reply = jsonDecode(result.body);
        if (reply is! Map ||
            reply['source_id'] != source.id ||
            reply['label'] != source.label) {
          return;
        }
        remote[source.id] = source.label;
        await store.applyIncomeSources(origin, [source]);
      }
      final result = await _request(
        client,
        endpoint.resolve('/v1/events'),
        token: token,
        payload: row.payload,
      );
      if (_acknowledgedId(result, row.id) != null) {
        await store.markIncome(origin, row.id, 'sent');
      } else if (result.status == 409 &&
          _desktopError(result.body) == 'relation_not_ready') {
        continue;
      } else if ([400, 409, 413, 415, 422].contains(result.status)) {
        await store.markIncome(origin, row.id, 'blocked');
      } else {
        return;
      }
    }
  }

  Future<void> _retry(QueueRow row, {String reason = 'Waiting to retry'}) =>
      outbox.fail(
        row.id,
        DateTime.now().add(retryDelay(row.attempts)).millisecondsSinceEpoch,
        reason,
        false,
      );

  String? _desktopError(String body) {
    try {
      final payload = jsonDecode(body);
      if (payload is Map && payload['error'] is String) {
        return payload['error'] as String;
      }
    } on FormatException {
      return null;
    }
    return null;
  }

  String? _acknowledgedId(({int status, String body}) response, String id) {
    if (response.status != 200 && response.status != 201) return null;
    try {
      final value = jsonDecode(response.body);
      if (value is! Map || value['event_id'] != id) return null;
      final transactionId = value['transaction_id'];
      return transactionId is String && ledgerUuid.hasMatch(transactionId)
          ? transactionId
          : null;
    } on FormatException {
      return null;
    }
  }

  Future<_LedgerRead> _pullLedger(
    HttpClient client,
    Uri endpoint,
    String token,
  ) => _pullHistory(
    client,
    endpoint,
    token,
    '/v1/transactions',
    load: () async =>
        (cursor: await outbox.ledgerCursor(endpoint.origin), complete: null),
    parse: (record) {
      final entry = LedgerEntry.fromMap(record);
      if (entry.transactionId == null) {
        throw const FormatException('Missing transaction ID');
      }
      return entry;
    },
    write: (cursor, entries, replace, _) => outbox.applyLedgerPage(
      endpoint.origin,
      cursor,
      entries,
      replace: replace,
    ),
  );

  Future<_LedgerRead> _pullCashFlow(
    HttpClient client,
    Uri endpoint,
    String token,
    CashFlowStore store,
  ) => _pullHistory(
    client,
    endpoint,
    token,
    '/v2/transactions',
    load: () => store.checkpoint(endpoint.origin),
    parse: CashFlowRecord.fromMap,
    write: (cursor, entries, replace, complete) => store.applyPage(
      endpoint.origin,
      cursor,
      entries,
      replace: replace,
      complete: complete,
    ),
  );

  Future<_LedgerRead> _pullExpenseFeed(
    HttpClient client,
    Uri endpoint,
    String token,
    CategoryLedgerOutbox store,
    int version,
  ) => _pullHistory(
    client,
    endpoint,
    token,
    '/v$version/transactions',
    load: () async {
      final cursor = await store.cursorForFeed(endpoint.origin, version);
      return (cursor: cursor, complete: cursor == null ? false : null);
    },
    parse: (record) {
      if (version == 3) {
        if (const {'income', 'refund', 'transfer'}.contains(record['kind'])) {
          return null;
        }
        if (record['kind'] != 'expense' ||
            !record.containsKey('category_node_id')) {
          throw const FormatException('Invalid expense feed record');
        }
      }
      final entry = LedgerEntry.fromMap(record);
      if (entry.transactionId == null) {
        throw const FormatException('Missing transaction ID');
      }
      return entry;
    },
    write: (cursor, entries, replace, _) => store.applyExpensePage(
      endpoint.origin,
      version,
      cursor,
      entries,
      replace: replace,
    ),
    categoryAware: version == 3,
  );

  Future<_LedgerRead> _pullHistory<T>(
    HttpClient client,
    Uri endpoint,
    String token,
    String path, {
    required Future<({String? cursor, bool? complete})> Function() load,
    required T? Function(Map<Object?, Object?>) parse,
    required Future<void> Function(String?, List<T>, bool, bool) write,
    bool categoryAware = false,
  }) async {
    try {
      final checkpoint = await load();
      var cursor = checkpoint.cursor;
      var complete = checkpoint.complete;
      var resetUsed = false;
      var replace = false;
      String? source;
      for (var page = 0; page < 8; page++) {
        final uri = endpoint
            .resolve(path)
            .replace(
              queryParameters: cursor == null ? null : {'after': cursor},
            );
        final response = await _request(
          client,
          uri,
          token: token,
          limit: 262144,
        );
        switch (response.status) {
          case 404:
            return _LedgerRead.unsupported;
          case 401:
            return _LedgerRead.unauthorized;
          case 409 when cursor != null && !resetUsed:
            if (_desktopError(response.body) != 'cursor_reset_required') {
              return _LedgerRead.offline;
            }
            cursor = null;
            resetUsed = true;
            replace = true;
            source = null;
            continue;
          case 200:
            break;
          default:
            return _LedgerRead.offline;
        }
        final payload = jsonDecode(response.body);
        if (payload is! Map) return _LedgerRead.offline;
        if (categoryAware) {
          final database = payload['database_id'];
          if (database is! String ||
              !RegExp(r'^[0-9a-f]{32}$').hasMatch(database) ||
              (source != null && database != source)) {
            return _LedgerRead.offline;
          }
          source = database;
        }
        final more = payload['has_more'];
        final next = payload['next_cursor'];
        final records = payload['records'];
        if (more is! bool ||
            records is! List ||
            (next != null && (next is! String || next.isEmpty)) ||
            (more && (next == null || next == cursor))) {
          return _LedgerRead.offline;
        }
        final entries = <T>[];
        for (final record in records) {
          if (record is! Map) return _LedgerRead.offline;
          final entry = parse(record);
          if (entry != null) entries.add(entry);
        }
        final nextCursor = (next as String?) ?? cursor;
        if (entries.isNotEmpty ||
            nextCursor != cursor ||
            replace ||
            (complete != null && complete != !more)) {
          await write(nextCursor, entries, replace, !more);
        }
        replace = false;
        cursor = nextCursor;
        if (complete != null) complete = !more;
        if (!more) return _LedgerRead.ready;
      }
      return _LedgerRead.ready;
    } on IOException {
      return _LedgerRead.offline;
    } on TimeoutException {
      return _LedgerRead.offline;
    } on FormatException {
      return _LedgerRead.offline;
    } on PlatformException {
      return _LedgerRead.offline;
    }
  }

  Future<({int status, String body})> _request(
    HttpClient client,
    Uri uri, {
    String? token,
    String? payload,
    String? method,
    int limit = 4096,
  }) async {
    Future<({int status, String body})> send() async {
      final request = await client.openUrl(
        method ?? (payload == null ? 'GET' : 'POST'),
        uri,
      );
      request.followRedirects = false;
      if (token != null) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      if (payload != null) {
        request.headers.contentType = ContentType.json;
        final bytes = utf8.encode(payload);
        request.contentLength = bytes.length;
        request.add(bytes);
      }
      final response = await request.close();
      final bytes = <int>[];
      await for (final chunk in response) {
        if (bytes.length + chunk.length > limit) {
          throw const HttpException('Response too large');
        }
        bytes.addAll(chunk);
      }
      return (status: response.statusCode, body: utf8.decode(bytes));
    }

    return send().timeout(const Duration(seconds: 8));
  }
}
