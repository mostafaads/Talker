import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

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

class AndroidOutbox implements Outbox {
  const AndroidOutbox();

  static const channel = MethodChannel('com.talkerapp.talker/outbox');

  @override
  Future<void> enqueue(String merchant, int amount, String categoryId) =>
      channel.invokeMethod<void>('enqueue', {
        'merchant': merchant,
        'amount': amount,
        'category': categoryId,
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
  Future<List<QueueRow>> due({bool includeCategorized = true}) async {
    final rows = (await channel.invokeListMethod<dynamic>('due', {
      'includeCategorized': includeCategorized,
    }))!;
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
  Future<List<LedgerEntry>> ledger() async {
    final rows = (await channel.invokeListMethod<Map<Object?, Object?>>(
      'ledger',
    ))!;
    return rows.map(LedgerEntry.fromMap).toList();
  }

  @override
  Future<String?> ledgerCursor(String endpoint) =>
      channel.invokeMethod<String>('ledgerCursor', {'endpoint': endpoint});

  @override
  Future<void> applyLedgerPage(
    String endpoint,
    String? cursor,
    List<LedgerEntry> records, {
    bool replace = false,
  }) => channel.invokeMethod<void>('applyLedgerPage', {
    'endpoint': endpoint,
    'cursor': cursor,
    'records': jsonEncode(records.map((item) => item.toMap()).toList()),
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
  DesktopSync(this.outbox);
  final Outbox outbox;
  bool _running = false;

  Future<String> run(Uri endpoint, String token) async {
    if (_running) return 'Sync in progress';
    _running = true;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final health = await _request(client, endpoint.resolve('/health'));
      if (health.status != 200) return 'Desktop unavailable';
      if (token.isEmpty) return 'Desktop reachable. Enter its sync token.';
      final history = await _pullLedger(client, endpoint, token);
      if (history == _LedgerRead.unauthorized) {
        return 'Desktop rejected the sync token';
      }
      final rows = await outbox.due(
        includeCategorized: history == _LedgerRead.ready,
      );
      for (final row in rows) {
        try {
          final response = await _request(
            client,
            endpoint.resolve('/v1/events'),
            token: token,
            payload: row.payload,
          );
          if (response.status == 401) return 'Desktop rejected the sync token';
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
        } on IOException {
          await _retry(row);
          return 'Sync interrupted. Changes are saved on this phone.';
        } on TimeoutException {
          await _retry(row);
          return 'Sync timed out. Changes are saved on this phone.';
        }
      }
      return switch (history) {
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
  ) async {
    try {
      var cursor = await outbox.ledgerCursor(endpoint.origin);
      var resetUsed = false;
      var replace = false;
      for (var page = 0; page < 8; page++) {
        final uri = endpoint
            .resolve('/v1/transactions')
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
            continue;
          case 200:
            break;
          default:
            return _LedgerRead.offline;
        }
        final payload = jsonDecode(response.body);
        if (payload is! Map) return _LedgerRead.offline;
        final more = payload['has_more'];
        final next = payload['next_cursor'];
        final records = payload['records'];
        if (more is! bool ||
            records is! List ||
            (next != null && (next is! String || next.isEmpty)) ||
            (more && (next == null || next == cursor))) {
          return _LedgerRead.offline;
        }
        final entries = <LedgerEntry>[];
        for (final record in records) {
          if (record is! Map) return _LedgerRead.offline;
          final entry = LedgerEntry.fromMap(record);
          if (entry.transactionId == null) return _LedgerRead.offline;
          entries.add(entry);
        }
        final nextCursor = (next as String?) ?? cursor;
        if (entries.isNotEmpty || nextCursor != cursor || replace) {
          await outbox.applyLedgerPage(
            endpoint.origin,
            nextCursor,
            entries,
            replace: replace,
          );
        }
        replace = false;
        cursor = nextCursor;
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
    int limit = 4096,
  }) async {
    Future<({int status, String body})> send() async {
      final request = await client.openUrl(
        payload == null ? 'GET' : 'POST',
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
