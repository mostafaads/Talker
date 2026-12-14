import 'dart:io';

import 'archive_client.dart';
import 'archive_retention.dart';
import 'ledger_archive_schedule.dart';
import 'sync.dart' show CashFlowStatement;

typedef LedgerArchiveExecutionState = ({
  ArchiveTransferPreferences? preferences,
  ArchiveNetwork network,
  CashFlowStatement? statement,
  Set<String>? pendingCategoryCorrections,
});

/// Attempts one pending bundle with the existing resumable ledger client.
/// The state reader returns null when the requested origin is no longer active.
class LedgerArchiveExecution {
  LedgerArchiveExecution({
    required this.readState,
    required this.now,
    this.createHttpClient,
    this.syntheticLoopback = false,
  });

  final Future<LedgerArchiveExecutionState?> Function(String origin) readState;
  final DateTime Function() now;
  final HttpClient Function()? createHttpClient;
  final bool syntheticLoopback;

  /// Returns the desktop's verified time, or null when policy defers the attempt.
  /// The caller supplies the original file from the verified staging read.
  /// A later attempt repeats registration with the same manifest to resume.
  Future<DateTime?> run({
    required Uri endpoint,
    required String token,
    required StagedLedgerArchive bundle,
    required File stagedFile,
  }) async {
    Future<bool> eligible() async {
      final origin = endpoint.origin;
      final state = await readState(origin);
      return state != null &&
          chooseScheduledLedgerArchive(
                origin: origin,
                now: now(),
                network: state.network,
                preferences: state.preferences,
                pendingBundle: bundle,
                statement: state.statement,
                pendingCategoryCorrections: state.pendingCategoryCorrections,
              ) !=
              null;
    }

    if (!await eligible()) return null;
    final client = ArchiveClient(
      endpoint: endpoint,
      token: token,
      canTransfer: eligible,
      createHttpClient: createHttpClient,
      syntheticLoopback: syntheticLoopback,
    );
    try {
      final verifiedAt = await client.upload(
        stagedFile,
        bundle.manifest,
        payload: ArchivePayload.ledgerBundle,
      );
      return await eligible() ? verifiedAt : null;
    } on ArchiveTransferDeferred {
      return null;
    }
  }
}
