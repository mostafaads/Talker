import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'archive_client.dart';
import 'archive_retention.dart';

class LedgerArchiveSchedule {
  LedgerArchiveSchedule(
    this.channel, {
    DateTime Function()? now,
    this.syntheticLoopback = false,
  }) : _now = now ?? DateTime.now;

  final MethodChannel channel;
  final DateTime Function() _now;
  final bool syntheticLoopback;
  DateTime? _retryAt;
  String? _lastOrigin;
  bool _running = false;

  Future<void> run(
    Uri endpoint,
    String token, {
    required bool Function() connectionIsCurrent,
  }) async {
    if (_running ||
        !connectionIsCurrent() ||
        !RegExp(r'^[!-~]{32,}$').hasMatch(token)) {
      return;
    }
    final origin = endpoint.origin;
    final arguments = {'origin': origin};
    final retryAt = _retryAt;
    if (_lastOrigin == origin && retryAt != null && _now().isBefore(retryAt)) {
      return;
    }
    _running = true;
    Future<bool> canTransfer() async {
      if (!connectionIsCurrent()) return false;
      final values = await channel.invokeMapMethod<String, Object?>(
        'archivePreferences',
        arguments,
      );
      if (values == null) return false;
      final policy = ArchiveTransferPreferences.fromPlatform(values);
      if (!policy.automatic || !policy.isInWindow(_now())) return false;
      final networkAllowed =
          await channel.invokeMethod<bool>('backupNetworkAllowed') ?? false;
      return connectionIsCurrent() &&
          networkAllowed &&
          policy.isInWindow(_now());
    }

    try {
      if (!await canTransfer()) return;
      final pending = await channel.invokeMapMethod<String, String>(
        'pendingLedgerUpload',
        arguments,
      );
      if (pending == null) return;
      final path = pending['path'];
      final definition = pending['manifest'];
      if (path == null || definition == null) {
        throw const FormatException('Incomplete local archive');
      }
      final fields = jsonDecode(definition);
      if (fields case {
        'transfer_id': final String transferId,
        'evidence_id': final String evidenceId,
        'byte_count': final int byteCount,
        'sha256': final String sha256,
      }) {
        final manifest = ArchiveManifest(
          transferId,
          evidenceId,
          byteCount,
          sha256,
        );
        final client = ArchiveClient(
          endpoint: endpoint,
          token: token,
          canTransfer: canTransfer,
          syntheticLoopback: syntheticLoopback,
        );
        final verified = await client.upload(
          File(path),
          manifest,
          payload: ArchivePayload.ledgerBundle,
        );
        if (await channel.invokeMethod<bool>('saveLedgerWirelessReceipt', {
              ...arguments,
              'transferId': manifest.transferId,
              'verifiedAt': verified.toIso8601String(),
            }) !=
            true) {
          throw const ArchiveException(
            'Could not save the verified archive receipt.',
          );
        }
        _retryAt = null;
      } else {
        throw const FormatException('Invalid local archive manifest');
      }
    } on Exception {
      // Keep the protected bundle. The next allowed attempt resumes on the desktop.
      _lastOrigin = origin;
      _retryAt = _now().add(const Duration(minutes: 2));
    } finally {
      _running = false;
    }
  }
}
