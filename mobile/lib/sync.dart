import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

typedef QueueRow = ({String id, String payload, int attempts});
typedef QueueStatus = ({
  int queued,
  int blocked,
  int bytes,
  int? lastSync,
  String? error,
});

abstract interface class Outbox {
  Future<void> enqueue(String merchant, int amount);
  Future<QueueStatus> status();
  Future<List<QueueRow>> due();
  Future<void> acknowledge(String id);
  Future<void> fail(String id, int retryAt, String error, bool blocked);
}

class AndroidOutbox implements Outbox {
  const AndroidOutbox();

  static const _channel = MethodChannel('com.talkerapp.talker/outbox');

  @override
  Future<void> enqueue(String merchant, int amount) => _channel
      .invokeMethod<void>('enqueue', {'merchant': merchant, 'amount': amount});

  @override
  Future<QueueStatus> status() async {
    final data = (await _channel.invokeMapMethod<String, dynamic>('status'))!;
    return (
      queued: data['queued'] as int,
      blocked: data['blocked'] as int,
      bytes: data['bytes'] as int,
      lastSync: data['lastSync'] as int?,
      error: data['error'] as String?,
    );
  }

  @override
  Future<List<QueueRow>> due() async {
    final rows = (await _channel.invokeListMethod<dynamic>('due'))!;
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
  Future<void> acknowledge(String id) =>
      _channel.invokeMethod<void>('acknowledge', {'id': id});

  @override
  Future<void> fail(String id, int retryAt, String error, bool blocked) =>
      _channel.invokeMethod<void>('fail', {
        'id': id,
        'retryAt': retryAt,
        'error': error,
        'blocked': blocked,
      });
}

int? parseEgp(String input) {
  final match = RegExp(
    r'^([0-9]{1,7})(?:\.([0-9]{1,2}))?$',
  ).firstMatch(input.trim());
  if (match == null) return null;
  final amount =
      int.parse(match[1]!) * 100 + int.parse((match[2] ?? '').padRight(2, '0'));
  return amount > 0 ? amount : null;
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

class DesktopSync {
  DesktopSync(this.outbox);
  final Outbox outbox;
  bool _running = false;
  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  );

  Future<String> run(Uri endpoint, String token) async {
    if (_running) return 'Sync in progress';
    _running = true;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final health = await _request(client, endpoint.resolve('/health'));
      if (health.status != 200) return 'Desktop unavailable';
      if (token.isEmpty) return 'Desktop reachable. Enter its sync token.';
      for (final row in await outbox.due()) {
        try {
          final response = await _request(
            client,
            endpoint.resolve('/v1/events'),
            token: token,
            payload: row.payload,
          );
          if (response.status == 401) return 'Desktop rejected the sync token';
          if ([400, 409, 413, 415, 422].contains(response.status)) {
            await outbox.fail(row.id, 0, 'Desktop rejected event', true);
            continue;
          }
          if (!_accepted(response, row.id)) {
            await _retry(row);
            return 'Desktop did not acknowledge an event';
          }
          await outbox.acknowledge(row.id);
        } on IOException {
          await _retry(row);
          return 'Sync interrupted. Changes are saved on this phone.';
        } on TimeoutException {
          await _retry(row);
          return 'Sync timed out. Changes are saved on this phone.';
        }
      }
      return 'Desktop reachable';
    } on IOException {
      return 'Desktop offline or TLS unavailable';
    } on TimeoutException {
      return 'Desktop connection timed out';
    } finally {
      client.close(force: true);
      _running = false;
    }
  }

  Future<void> _retry(QueueRow row) => outbox.fail(
    row.id,
    DateTime.now().add(retryDelay(row.attempts)).millisecondsSinceEpoch,
    'Waiting to retry',
    false,
  );

  bool _accepted(({int status, String body}) response, String id) {
    if (response.status != 200 && response.status != 201) return false;
    try {
      final value = jsonDecode(response.body);
      return value is Map &&
          value['event_id'] == id &&
          value['transaction_id'] is String &&
          _uuid.hasMatch(value['transaction_id'] as String);
    } on FormatException {
      return false;
    }
  }

  Future<({int status, String body})> _request(
    HttpClient client,
    Uri uri, {
    String? token,
    String? payload,
  }) async {
    Future<({int status, String body})> send() async {
      final request = await client.openUrl(
        payload == null ? 'GET' : 'POST',
        uri,
      );
      request.followRedirects = false;
      if (payload != null) {
        request.headers.contentType = ContentType.json;
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
        final bytes = utf8.encode(payload);
        request.contentLength = bytes.length;
        request.add(bytes);
      }
      final response = await request.close();
      final bytes = <int>[];
      await for (final chunk in response) {
        if (bytes.length + chunk.length > 4096) {
          throw const HttpException('Response too large');
        }
        bytes.addAll(chunk);
      }
      return (
        status: response.statusCode,
        body: utf8.decode(bytes, allowMalformed: true),
      );
    }

    return send().timeout(const Duration(seconds: 8));
  }
}
