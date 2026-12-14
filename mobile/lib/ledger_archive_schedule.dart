import 'archive_client.dart'
    show ArchiveClient, ArchiveManifest, ArchivePayload;
import 'archive_retention.dart';
import 'sync.dart' show CashFlowStatement;

/// The manifest and membership from a verified private staging read.
class StagedLedgerArchive {
  StagedLedgerArchive({
    required this.origin,
    required this.manifest,
    required Iterable<String> transactionIds,
  }) : transactionIds = List.unmodifiable(transactionIds);

  final String origin;
  final ArchiveManifest manifest;
  final List<String> transactionIds;
}

/// Selects an existing pending bundle for the current attempt without I/O.
/// A missing schedule, statement, or correction queue defers the attempt.
StagedLedgerArchive? chooseScheduledLedgerArchive({
  required String origin,
  required DateTime now,
  required ArchiveNetwork network,
  required ArchiveTransferPreferences? preferences,
  required StagedLedgerArchive? pendingBundle,
  required CashFlowStatement? statement,
  required Set<String>? pendingCategoryCorrections,
}) {
  if (preferences?.allowsAutomaticTransfer(now, network) != true ||
      pendingBundle == null ||
      pendingBundle.origin != origin ||
      pendingBundle.manifest.bytes > ArchivePayload.ledgerBundle.maxBytes ||
      statement == null ||
      !statement.complete ||
      pendingCategoryCorrections == null) {
    return null;
  }

  final ids = pendingBundle.transactionIds;
  if (ids.isEmpty ||
      ids.length > ArchiveClient.ledgerCandidateLimit ||
      ids.toSet().length != ids.length) {
    return null;
  }

  final confirmed = {
    for (final row in statement.entries) row.transactionId: row,
  };
  for (final id in ids) {
    final row = confirmed[id];
    if (!archiveEligible(
      recordedAt: row?.occurredAt,
      now: now,
      fullySynced: row != null,
      reviewResolved: !pendingCategoryCorrections.contains(id),
    )) {
      // Membership is frozen. Even one blocked member defers the whole bundle.
      return null;
    }
  }
  return pendingBundle;
}
