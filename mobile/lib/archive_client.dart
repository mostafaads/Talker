import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'cash_flow.dart';
import 'ledger.dart';
import 'sync.dart' show desktopEndpoint;

class ArchiveManifest {
  ArchiveManifest(this.transferId, this.evidenceId, this.bytes, this.sha256) {
    if (!_uuid.hasMatch(transferId) ||
        !_uuid.hasMatch(evidenceId) ||
        bytes <= 0 ||
        bytes > 15 * 1024 * 1024 ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha256)) {
      throw const FormatException('Invalid evidence manifest');
    }
  }

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  );

  final String transferId;
  final String evidenceId;
  final int bytes;
  final String sha256;

  Map<String, Object> toJson() => {
    'transfer_id': transferId,
    'evidence_id': evidenceId,
    'byte_count': bytes,
    'sha256': sha256,
  };
}

class ArchiveException implements Exception {
  const ArchiveException(this.message);
  final String message;
}

class ArchiveTransferDeferred extends ArchiveException {
  const ArchiveTransferDeferred()
    : super('Backup is waiting for an allowed connection.');
}

enum ArchivePayload {
  receipt('/v1/archive/transfers', 15 * 1024 * 1024),
  ledgerBundle('/v1/ledger-archive/transfers', 4 * 1024 * 1024);

  const ArchivePayload(this.path, this.maxBytes);

  final String path;
  final int maxBytes;
}

class ArchiveClient {
  ArchiveClient({
    required this.endpoint,
    required this.token,
    required this.canTransfer,
    bool syntheticLoopback = false,
    HttpClient Function()? createHttpClient,
  }) : _createHttpClient = createHttpClient ?? HttpClient.new {
    if (desktopEndpoint(endpoint.toString(), debug: syntheticLoopback) ==
            null ||
        !RegExp(r'^[!-~]{32,}$').hasMatch(token)) {
      throw const ArchiveException('Enter a valid desktop URL and sync token.');
    }
  }

  final Uri endpoint;
  final String token;
  final Future<bool> Function() canTransfer;
  final HttpClient Function() _createHttpClient;

  static const _chunkSize = 1024 * 1024;
  static const ledgerCandidateLimit = 128;

  Future<String> loadLedgerArchiveRecords(List<CashFlowRecord> selected) async {
    final records = {for (final row in selected) row.transactionId: row};
    if (records.length != selected.length ||
        records.isEmpty ||
        records.length > ledgerCandidateLimit) {
      throw const ArchiveException('Choose a valid group of ledger records.');
    }
    final ids = records.keys.toList()..sort();
    final client = _createHttpClient()
      ..connectionTimeout = const Duration(seconds: 5);
    try {
      final status = await _send(
        client,
        'POST',
        endpoint.resolve('/v1/ledger-archive/candidates'),
        body: utf8.encode(jsonEncode({'transaction_ids': ids})),
        type: ContentType.json,
        responseLimit: ArchivePayload.ledgerBundle.maxBytes,
      );
      final canonical = status['records'];
      if (status.length != 1 ||
          canonical is! List ||
          canonical.length != ids.length) {
        throw const ArchiveException(
          'The desktop returned an incomplete ledger selection.',
        );
      }
      var evidenceCount = 0;
      for (var index = 0; index < ids.length; index++) {
        final id = ids[index];
        final local = records[id]!;
        final row = canonical[index];
        final date = cairoDay(
          local.occurredAt,
        ).toIso8601String().substring(0, 10);
        if (row is! Map ||
            row.length != 7 ||
            row['transaction_id'] != id ||
            row['event_id'] != local.eventId ||
            row['kind'] != local.kind.name ||
            row['amount_minor'] is! int ||
            row['amount_minor'] != local.amount ||
            row['currency'] != local.currency ||
            row['cairo_date'] != date ||
            row['evidence_ids'] is! List) {
          throw const ArchiveException(
            'The ledger changed. Sync it before preparing an archive.',
          );
        }
        final evidence = row['evidence_ids'] as List;
        evidenceCount += evidence.length;
        String? previous;
        for (final id in evidence) {
          if (id is! String ||
              !ledgerUuid.hasMatch(id) ||
              (previous != null && previous.compareTo(id) >= 0)) {
            throw const ArchiveException(
              'The desktop returned invalid ledger evidence.',
            );
          }
          previous = id;
        }
        if (evidenceCount > 50000) {
          throw const ArchiveException(
            'This ledger bundle has too many evidence references.',
          );
        }
      }
      return jsonEncode(canonical);
    } finally {
      client.close(force: true);
    }
  }

  Future<DateTime> upload(
    File file,
    ArchiveManifest manifest, {
    ArchivePayload payload = ArchivePayload.receipt,
  }) async {
    if (manifest.bytes > payload.maxBytes) {
      throw const ArchiveException(
        'This archive exceeds the desktop upload limit.',
      );
    }
    final client = _createHttpClient()
      ..connectionTimeout = const Duration(seconds: 5);
    try {
      final fileHandle = await file.open();
      try {
        if (await fileHandle.length() != manifest.bytes) {
          throw const ArchiveException(
            'The saved file no longer matches its backup record.',
          );
        }
        var status = await _send(
          client,
          'POST',
          endpoint.resolve(payload.path),
          body: utf8.encode(jsonEncode(manifest.toJson())),
          type: ContentType.json,
        );
        final path = '${payload.path}/${manifest.transferId}';
        var corrections = 0;
        while (true) {
          final offset = _offset(status, manifest);
          final receipt = status['receipt'];
          if (receipt != null) {
            return _verifiedAt(receipt, offset, manifest);
          }
          if (offset == manifest.bytes) {
            status = await _send(
              client,
              'POST',
              endpoint.resolve('$path/finish'),
              allowOffsetConflict: true,
            );
            if (status['receipt'] == null && status['error'] == null) {
              throw const ArchiveException(
                'The desktop did not confirm the backup.',
              );
            }
          } else {
            await fileHandle.setPosition(offset);
            final length = min(_chunkSize, manifest.bytes - offset);
            final bytes = await fileHandle.read(length);
            if (bytes.length != length) {
              throw const ArchiveException(
                'The saved file changed during backup.',
              );
            }
            status = await _send(
              client,
              'PATCH',
              endpoint
                  .resolve(path)
                  .replace(queryParameters: {'offset': '$offset'}),
              body: bytes,
              type: ContentType.binary,
              allowOffsetConflict: true,
            );
            if (status['error'] == null &&
                _offset(status, manifest) < offset + length) {
              throw const ArchiveException(
                'The desktop returned an invalid backup offset.',
              );
            }
          }
          if (status['error'] == 'archive_offset_mismatch' &&
              ++corrections > 3) {
            throw const ArchiveException(
              'The desktop could not agree on the backup position. Try again.',
            );
          }
        }
      } finally {
        await fileHandle.close();
      }
    } finally {
      client.close(force: true);
    }
  }

  int _offset(Map<String, dynamic> status, ArchiveManifest manifest) {
    final offset = status['next_offset'];
    if (offset is! int || offset < 0 || offset > manifest.bytes) {
      throw const ArchiveException(
        'The desktop returned an invalid backup offset.',
      );
    }
    return offset;
  }

  DateTime _verifiedAt(Object receipt, int offset, ArchiveManifest manifest) {
    if (receipt is Map && offset == manifest.bytes) {
      final expected = manifest.toJson();
      final received = receipt['manifest'];
      final verified = receipt['verified_at'];
      final instant = verified is String ? DateTime.tryParse(verified) : null;
      if (received is Map &&
          received.length == expected.length &&
          received['byte_count'] is int &&
          expected.entries.every(
            (field) => received[field.key] == field.value,
          ) &&
          instant != null &&
          instant.isUtc) {
        return instant;
      }
    }
    throw const ArchiveException(
      'The desktop receipt did not match this backup.',
    );
  }

  Future<Map<String, dynamic>> _send(
    HttpClient client,
    String method,
    Uri uri, {
    List<int>? body,
    ContentType? type,
    bool allowOffsetConflict = false,
    int responseLimit = 8192,
  }) async {
    if (!await canTransfer()) throw const ArchiveTransferDeferred();
    Future<Map<String, dynamic>> exchange() async {
      final request = await client.openUrl(method, uri);
      // Establishing the connection can outlast the allowed window.
      request.done.ignore();
      if (!await canTransfer()) {
        request.abort();
        throw const ArchiveTransferDeferred();
      }
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      if (body != null) {
        request.headers.contentType = type;
        request.contentLength = body.length;
        request.add(body);
      }
      final response = await request.close();
      final bytes = <int>[];
      await for (final chunk in response) {
        if (bytes.length + chunk.length > responseLimit) {
          throw const ArchiveException(
            'The desktop backup response was too large.',
          );
        }
        bytes.addAll(chunk);
      }
      try {
        final result = jsonDecode(utf8.decode(bytes));
        if (result is Map<String, dynamic>) {
          if (((response.statusCode == 200 || response.statusCode == 201) &&
                  result['error'] == null) ||
              (allowOffsetConflict &&
                  response.statusCode == 409 &&
                  result['error'] == 'archive_offset_mismatch' &&
                  result['receipt'] == null)) {
            return result;
          }
        }
      } on FormatException {
        // Use the HTTP status below when the desktop returns a non-JSON error.
      }
      throw ArchiveException(switch (response.statusCode) {
        401 => 'The desktop rejected the sync token.',
        404 => 'Archive backup is unavailable on this desktop.',
        409 => 'The desktop reported a conflicting backup.',
        413 => 'This archive exceeds the desktop upload limit.',
        422 => 'The desktop could not verify the archive.',
        _ => 'The desktop could not complete the backup. Try again.',
      });
    }

    return exchange().timeout(const Duration(seconds: 15));
  }
}
