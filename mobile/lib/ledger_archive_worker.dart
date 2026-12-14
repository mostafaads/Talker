import 'dart:io';

import 'ledger_archive_execution.dart';
import 'ledger_archive_storage.dart';
import 'sync.dart' show desktopEndpoint;

enum LedgerArchiveWorkerResult { deferred, noPendingBundle, completed }

/// One invocation. Android job registration is handled by the caller.
Future<LedgerArchiveWorkerResult> runLedgerArchiveWorker({
  required LedgerArchiveStorage storage,
  required Uri? endpoint,
  required String? token,
  required DateTime Function() now,
  HttpClient Function()? createHttpClient,
  bool syntheticLoopback = false,
}) async {
  if (endpoint == null ||
      desktopEndpoint(endpoint.toString(), debug: syntheticLoopback) == null ||
      token == null ||
      token.isEmpty) {
    return LedgerArchiveWorkerResult.deferred;
  }

  try {
    final origin = endpoint.origin;
    final state = await storage.readState(origin);
    if (state == null ||
        state.preferences?.allowsAutomaticTransfer(now(), state.network) !=
            true) {
      return LedgerArchiveWorkerResult.deferred;
    }

    final pending = await storage.loadPending(origin);
    if (pending == null) return LedgerArchiveWorkerResult.noPendingBundle;
    final verifiedAt =
        await LedgerArchiveExecution(
          readState: storage.readState,
          now: now,
          createHttpClient: createHttpClient,
          syntheticLoopback: syntheticLoopback,
        ).run(
          endpoint: endpoint,
          token: token,
          bundle: pending.bundle,
          stagedFile: pending.file,
        );
    if (verifiedAt == null ||
        !await storage.saveVerified(pending.bundle, verifiedAt)) {
      return LedgerArchiveWorkerResult.deferred;
    }
    return LedgerArchiveWorkerResult.completed;
  } on Exception {
    // Unavailable inputs or an interrupted request can be retried with the same bundle.
    return LedgerArchiveWorkerResult.deferred;
  }
}
