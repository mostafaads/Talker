import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'archive_client.dart' show ArchiveManifest;
import 'archive_retention.dart';
import 'ledger_archive_execution.dart';
import 'ledger_archive_schedule.dart';
import 'sync.dart' show AndroidCashFlow, AndroidOutbox;

typedef PendingLedgerUpload = ({StagedLedgerArchive bundle, File file});

/// An Android storage adapter for [LedgerArchiveExecution].
class LedgerArchiveStorage {
  const LedgerArchiveStorage({this.channel = AndroidOutbox.channel});

  final MethodChannel channel;

  Future<bool?> readAutomatic(String origin) =>
      channel.invokeMethod<bool>('ledgerArchiveAutomatic', {'origin': origin});

  Future<bool> setAutomatic(String origin, {required bool enabled}) async =>
      await channel.invokeMethod<bool>('setLedgerArchiveAutomatic', {
        'origin': origin,
        'enabled': enabled,
      }) ==
      true;

  Future<LedgerArchiveExecutionState?> readState(String origin) async {
    final values = await channel.invokeMapMethod<String, Object?>(
      'ledgerArchiveExecutionState',
      {'origin': origin},
    );
    if (values == null) return null;

    final start = values['startMinute'];
    final end = values['endMinute'];
    final statement = values['statement'] as Map?;
    final corrections = values['pendingCorrections'] as List?;
    return (
      preferences:
          start is int &&
              end is int &&
              start >= 0 &&
              start < 1440 &&
              end >= 0 &&
              end < 1440 &&
              start != end
          ? ArchiveTransferPreferences(
              automatic: values['automatic'] == true,
              allowMobileData: values['mobileData'] == true,
              startMinute: start,
              endMinute: end,
            )
          : null,
      network: switch (values['network']) {
        'wifi' => ArchiveNetwork.wifi,
        'mobileData' => ArchiveNetwork.mobileData,
        _ => ArchiveNetwork.offline,
      },
      statement: statement == null
          ? null
          : AndroidCashFlow.decodeStatement(statement),
      pendingCategoryCorrections: corrections?.cast<String>().toSet(),
    );
  }

  Future<PendingLedgerUpload?> loadPending(String origin) async {
    final values = await channel.invokeMapMethod<String, Object?>(
      'pendingLedgerWirelessUpload',
      {'origin': origin},
    );
    if (values == null) return null;
    if (values['origin'] != origin) {
      throw const FormatException(
        'The staged archive belongs to a different desktop.',
      );
    }
    final fields = jsonDecode(values['manifest'] as String);
    if (fields case {
      'transfer_id': final String transferId,
      'evidence_id': final String evidenceId,
      'byte_count': final int byteCount,
      'sha256': final String sha256,
    } when fields.length == 4) {
      return (
        bundle: StagedLedgerArchive(
          origin: origin,
          manifest: ArchiveManifest(transferId, evidenceId, byteCount, sha256),
          transactionIds: (values['transactionIds'] as List).cast<String>(),
        ),
        file: File(values['path'] as String),
      );
    }
    throw const FormatException('Invalid staged ledger archive manifest.');
  }

  /// Records the result returned by the execution service for this exact bundle.
  Future<bool> saveVerified(
    StagedLedgerArchive bundle,
    DateTime verifiedAt,
  ) async {
    if (!verifiedAt.isUtc) {
      throw const FormatException('Expected a UTC receipt time.');
    }
    return await channel.invokeMethod<bool>('saveLedgerWirelessReceipt', {
          'origin': bundle.origin,
          'manifest': jsonEncode(bundle.manifest.toJson()),
          'verifiedAt': verifiedAt.toIso8601String(),
        }) ==
        true;
  }
}
