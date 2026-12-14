import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'archive_client.dart';
import 'archive_retention.dart';
import 'ledger_archive_storage.dart';
import 'sync.dart' show AndroidCashFlow, AndroidOutbox;
import 'usb_archive_receipt.dart';
import 'usb_desktop_identity.dart';

class ArchivePreferencesPage extends StatefulWidget {
  const ArchivePreferencesPage({
    super.key,
    required this.channel,
    this.origin,
    this.desktopToken,
  });

  final MethodChannel channel;
  final String? origin;
  final String? desktopToken;

  @override
  State<ArchivePreferencesPage> createState() => _ArchivePreferencesPageState();
}

class _ArchivePreferencesPageState extends State<ArchivePreferencesPage> {
  late Future<ArchiveTransferPreferences?> _preferences = _load();
  late final Future<int?> _eligible = _countEligibleReceipts();
  late Future<String?> _desktopFingerprint = _loadDesktopFingerprint();
  late Future<int?> _savedReturn = _loadSavedReturn();
  late Future<int?> _ledgerCount = widget.channel.invokeMethod<int>(
    'stagedLedgerArchive',
    {'origin': widget.origin},
  );
  late Future<String?> _ledgerReturn = widget.channel.invokeMethod<String>(
    'verifiedLedgerReturn',
    {'origin': widget.origin},
  );
  bool _saving = false;

  Future<void> _verifyLedgerReturn() async {
    final origin = widget.origin;
    if (_saving || origin == null) return;
    setState(() => _saving = true);
    try {
      final verified = await widget.channel.invokeMethod<String>(
        'chooseUsbLedgerReturn',
        {'origin': origin},
      );
      if (verified != null && mounted) {
        setState(() {
          _ledgerReturn = Future.value(verified);
        });
      }
    } on PlatformException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('This desktop confirmation could not be verified.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _stageLedger() async {
    final origin = widget.origin;
    if (_saving || origin == null) return;
    setState(() => _saving = true);
    try {
      final statement = await const AndroidCashFlow().statement(origin);
      if (!statement.complete) {
        throw const ArchiveException(
          'Sync the ledger before preparing an archive.',
        );
      }
      final pendingCorrections =
          (await AndroidOutbox.channel.invokeListMethod<String>(
            'pendingCategoryCorrections',
            {'origin': origin},
          ))!.toSet();
      final now = DateTime.now();
      final eligible =
          statement.entries
              .where(
                (row) => archiveEligible(
                  recordedAt: row.occurredAt,
                  now: now,
                  fullySynced: true,
                  reviewResolved: !pendingCorrections.contains(
                    row.transactionId,
                  ),
                ),
              )
              .toList()
            ..sort((left, right) {
              final time = left.occurredAt.compareTo(right.occurredAt);
              return time != 0
                  ? time
                  : left.transactionId.compareTo(right.transactionId);
            });
      if (eligible.isEmpty) {
        throw const ArchiveException(
          'There are no older ledger transactions ready to archive.',
        );
      }
      final client = ArchiveClient(
        endpoint: Uri.parse(origin),
        token: widget.desktopToken ?? '',
        canTransfer: () async =>
            await widget.channel.invokeMethod<bool>('backupNetworkAllowed') ??
            false,
      );
      final records = await client.loadLedgerArchiveRecords(
        eligible.take(ArchiveClient.ledgerCandidateLimit).toList(),
      );
      if (!mounted) return;
      final count = await widget.channel.invokeMethod<int>(
        'freezeLedgerArchive',
        {'origin': origin, 'records': records},
      );
      if (count == null) {
        throw const ArchiveException('Could not prepare the ledger archive.');
      }
      if (mounted) {
        setState(() {
          _ledgerCount = Future.value(count);
        });
      }
    } on Exception catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is ArchiveException
                  ? error.message
                  : 'Could not prepare the ledger archive. Try again when the desktop is available.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<int?> _countEligibleReceipts() async {
    final origin = widget.origin;
    if (origin == null) return null;
    final rows = await widget.channel.invokeListMethod<Map>(
      'approvedArchiveCandidates',
      {'origin': origin},
    );
    final now = DateTime.now();
    return rows
        ?.where(
          (row) => archiveEligible(
            recordedAt: approvedReceiptArchiveDate(
              row['receiptDate'] as String,
            ),
            now: now,
            fullySynced: true,
            reviewResolved: true,
          ),
        )
        .length;
  }

  Future<ArchiveTransferPreferences?> _load() async {
    final values = await widget.channel.invokeMapMethod<String, Object?>(
      'archivePreferences',
    );
    if (values == null) return null;
    final start = values['startMinute'] as int;
    final end = values['endMinute'] as int;
    return ArchiveTransferPreferences(
      allowMobileData: values['mobileData'] == true,
      startMinute: start < 0 ? 0 : start,
      endMinute: end < 0 ? 0 : end,
    );
  }

  Future<void> _save(String method, Map<String, Object> values) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      if (await widget.channel.invokeMethod<bool>(method, values) != true) {
        throw PlatformException(code: 'ARCHIVE_PREFS');
      }
      if (mounted) {
        final updated = _load();
        setState(() {
          _preferences = updated;
        });
      }
    } on PlatformException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not save the archive preference'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<String?> _loadDesktopFingerprint() {
    final origin = widget.origin;
    if (origin == null) return Future.value(null);
    return widget.channel.invokeMethod<String>('usbDesktopFingerprint', {
      'origin': origin,
    });
  }

  Future<void> _pairDesktop() async {
    final origin = widget.origin;
    if (_saving || origin == null) return;
    setState(() => _saving = true);
    try {
      final text = await widget.channel.invokeMethod<String>(
        'chooseUsbDesktopIdentity',
      );
      if (text == null || !mounted) return;
      final identity = UsbDesktopIdentity.parse(text);
      if (identity == null) throw PlatformException(code: 'USB_IDENTITY');
      final values = {
        'origin': origin,
        'keyId': identity.keyId,
        'publicKey': identity.publicKey,
      };
      final valid = await widget.channel.invokeMethod<bool>(
        'validateUsbDesktopIdentity',
        values,
      );
      if (valid != true) throw PlatformException(code: 'USB_IDENTITY');
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Compare desktop fingerprint'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Compare all 16 groups with the fingerprint shown on your desktop.',
              ),
              const SizedBox(height: 12),
              SelectableText(identity.fingerprint),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Fingerprint matches'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      if (await widget.channel.invokeMethod<bool>(
            'confirmUsbDesktopIdentity',
            values,
          ) !=
          true) {
        throw PlatformException(code: 'USB_IDENTITY');
      }
      if (mounted) {
        final next = _loadDesktopFingerprint();
        setState(() {
          _desktopFingerprint = next;
        });
      }
    } on PlatformException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not pair this desktop identity')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _verifyUsbReturn() async {
    final origin = widget.origin;
    if (_saving || origin == null) return;
    setState(() => _saving = true);
    try {
      final data = await widget.channel.invokeMapMethod<String, Object?>(
        'chooseUsbReturn',
        {'origin': origin},
      );
      if (data == null || !mounted) return;
      final batch = await _verifiedBatch(data);
      if (batch == null) throw const FormatException('Unverified USB return');
      if (!mounted) return;
      final saved = await widget.channel
          .invokeMethod<bool>('saveUsbVerifiedReturn', {
            'origin': origin,
            'batchId': batch.id,
            'keyId': data['keyId'],
            'files': data['files'],
          });
      if (saved != true) {
        throw const FormatException('Could not save the USB return');
      }
      if (mounted) {
        setState(() {
          _savedReturn = Future.value(batch.members.length);
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Verified ${batch.members.length} desktop receipts. Originals are still on this phone.',
            ),
          ),
        );
      }
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not verify the complete return folder. Originals are still on this phone.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<int?> _loadSavedReturn() async {
    final origin = widget.origin;
    if (origin == null) return null;
    final data = await widget.channel.invokeMapMethod<String, Object?>(
      'loadUsbSavedReturn',
      {'origin': origin},
    );
    return data == null ? null : (await _verifiedBatch(data))?.members.length;
  }

  Future<UsbArchiveBatch?> _verifiedBatch(Map<String, Object?> data) async {
    final batch = UsbArchiveBatch.fromJson(data['batch'] as String);
    final valid = await batch.verifyReturnedReceipts(
      files: Map<String, String>.from(data['files'] as Map),
      trustedKeyId: data['keyId'] as String,
      trustedPublicKey: base64Decode(data['publicKey'] as String),
      channel: widget.channel,
    );
    return valid ? batch : null;
  }

  Future<void> _prepareUsbFolder({bool ledger = false}) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final folder = await widget.channel.invokeMethod<String>(
        ledger ? 'copyStagedLedgerArchive' : 'prepareUsbArchive',
        {'origin': widget.origin},
      );
      if (folder != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('USB folder ready. Copy $folder to your desktop.'),
          ),
        );
      }
    } on PlatformException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not prepare the USB folder. Your receipts are safe.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  TimeOfDay _time(int minute) =>
      TimeOfDay(hour: minute ~/ 60, minute: minute % 60);

  int _minute(TimeOfDay time) => time.hour * 60 + time.minute;

  Future<void> _editWindow(ArchiveTransferPreferences policy) async {
    final start = await showTimePicker(
      context: context,
      initialTime: _time(policy.startMinute),
      helpText: 'Earliest transfer time',
    );
    if (start == null || !mounted) return;
    final end = await showTimePicker(
      context: context,
      initialTime: _time(policy.endMinute),
      helpText: 'Latest transfer time',
    );
    if (end == null || !mounted) return;
    if (start == end) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Choose two different times for the transfer window'),
        ),
      );
      return;
    }
    await _save('saveArchiveWindow', {
      'startMinute': _minute(start),
      'endMinute': _minute(end),
    });
  }

  @override
  Widget build(BuildContext context) {
    final cutoff = MaterialLocalizations.of(
      context,
    ).formatMediumDate(archiveCutoff(DateTime.now()));
    return Scaffold(
      appBar: AppBar(title: const Text('Archive settings')),
      body: FutureBuilder(
        future: _preferences,
        builder: (context, snapshot) {
          if (snapshot.hasError ||
              (snapshot.connectionState == ConnectionState.done &&
                  !snapshot.hasData)) {
            return Center(
              child: OutlinedButton(
                onPressed: () {
                  final retry = _load();
                  setState(() {
                    _preferences = retry;
                  });
                },
                child: const Text('Reload archive settings'),
              ),
            );
          }
          final policy = snapshot.data;
          if (policy == null) {
            return const Center(child: CircularProgressIndicator());
          }
          final window = policy.startMinute == policy.endMinute
              ? 'Choose a window in Cairo time'
              : '${_time(policy.startMinute).format(context)} to ${_time(policy.endMinute).format(context)} · Cairo time';
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Keep the last three months'),
                subtitle: Text(
                  'Keep items dated $cutoff or later on this phone.',
                ),
              ),
              FutureBuilder(
                future: _eligible,
                builder: (context, snapshot) {
                  final count = snapshot.data;
                  if (count == null) return const SizedBox.shrink();
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          count == 1
                              ? '1 dated receipt eligible'
                              : '$count dated receipts eligible',
                        ),
                        subtitle: const Text(
                          'Includes approved receipts synced to this desktop.',
                        ),
                      ),
                      if (count > 0)
                        OutlinedButton.icon(
                          onPressed: _saving ? null : _prepareUsbFolder,
                          icon: const Icon(Icons.usb),
                          label: const Text('Prepare USB folder'),
                        ),
                    ],
                  );
                },
              ),
              if (widget.origin != null)
                FutureBuilder(
                  future: _desktopFingerprint,
                  builder: (context, snapshot) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Pair USB desktop identity'),
                    subtitle: snapshot.data == null
                        ? null
                        : Text(
                            UsbDesktopIdentity.formatFingerprint(
                              snapshot.data!,
                            ),
                          ),
                    trailing: const Icon(Icons.verified_user_outlined),
                    onTap: _saving ? null : _pairDesktop,
                  ),
                ),
              if (widget.origin != null)
                FutureBuilder(
                  future: _desktopFingerprint,
                  builder: (context, snapshot) => snapshot.hasData
                      ? OutlinedButton.icon(
                          onPressed: _saving ? null : _verifyUsbReturn,
                          icon: const Icon(Icons.fact_check_outlined),
                          label: const Text('Verify USB return folder'),
                        )
                      : const SizedBox.shrink(),
                ),
              if (widget.origin != null)
                FutureBuilder(
                  future: _savedReturn,
                  builder: (context, snapshot) {
                    final count = snapshot.data;
                    if (count == null) return const SizedBox.shrink();
                    return Text(
                      count == 1
                          ? '1 desktop receipt verified'
                          : '$count desktop receipts verified',
                    );
                  },
                ),
              if (widget.origin != null && widget.desktopToken != null)
                FutureBuilder(
                  future: _ledgerCount,
                  builder: (context, snapshot) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Older ledger transactions'),
                        subtitle: Text(
                          snapshot.hasError
                              ? 'Could not read the prepared ledger archive'
                              : snapshot.data == null
                              ? 'Prepare a protected copy of older synced transactions.'
                              : '${snapshot.data} transactions prepared on this phone',
                        ),
                        trailing:
                            snapshot.connectionState == ConnectionState.done &&
                                !snapshot.hasError
                            ? TextButton(
                                onPressed: _saving
                                    ? null
                                    : snapshot.hasData
                                    ? () => _prepareUsbFolder(ledger: true)
                                    : _stageLedger,
                                child: Text(
                                  snapshot.hasData ? 'Copy for USB' : 'Prepare',
                                ),
                              )
                            : null,
                      ),
                      if (snapshot.hasData)
                        FutureBuilder(
                          future: _desktopFingerprint,
                          builder: (context, pairing) => pairing.hasData
                              ? FutureBuilder(
                                  future: _ledgerReturn,
                                  builder: (context, confirmation) =>
                                      confirmation.hasData
                                      ? const ListTile(
                                          contentPadding: EdgeInsets.zero,
                                          leading: Icon(
                                            Icons.verified_outlined,
                                          ),
                                          title: Text(
                                            'Ledger archive confirmed by desktop',
                                          ),
                                        )
                                      : OutlinedButton.icon(
                                          onPressed: _saving
                                              ? null
                                              : _verifyLedgerReturn,
                                          icon: const Icon(
                                            Icons.fact_check_outlined,
                                          ),
                                          label: const Text(
                                            'Verify ledger confirmation',
                                          ),
                                        ),
                                )
                              : const SizedBox.shrink(),
                        ),
                    ],
                  ),
                ),
              _ScheduledLedgerOptIn(
                key: ValueKey(widget.origin),
                origin: widget.origin,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Allow mobile data for backups'),
                subtitle: Text(
                  policy.allowMobileData
                      ? 'Wi-Fi or mobile data'
                      : 'Wi-Fi only',
                ),
                value: policy.allowMobileData,
                onChanged: _saving
                    ? null
                    : (allow) => _save('backupAllowData', {'allow': allow}),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Preferred transfer window'),
                subtitle: Text(window),
                trailing: const Icon(Icons.schedule_outlined),
                onTap: _saving ? null : () => _editWindow(policy),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ScheduledLedgerOptIn extends StatefulWidget {
  const _ScheduledLedgerOptIn({super.key, required this.origin});

  final String? origin;

  @override
  State<_ScheduledLedgerOptIn> createState() => _ScheduledLedgerOptInState();
}

class _ScheduledLedgerOptInState extends State<_ScheduledLedgerOptIn> {
  static const _storage = LedgerArchiveStorage();
  late Future<bool?> _automatic = _load();
  bool _saving = false;

  Future<bool?> _load() async {
    final origin = widget.origin;
    return origin == null ? null : _storage.readAutomatic(origin);
  }

  Future<void> _save(bool enabled) async {
    final origin = widget.origin;
    if (origin == null || _saving) return;
    setState(() => _saving = true);
    try {
      if (!await _storage.setAutomatic(origin, enabled: enabled)) {
        throw PlatformException(code: 'ARCHIVE_CONSENT');
      }
    } on PlatformException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not save the backup preference.'),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _automatic = _load();
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final origin = widget.origin;
    return FutureBuilder<bool?>(
      future: _automatic,
      builder: (context, snapshot) {
        final loaded = snapshot.connectionState == ConnectionState.done;
        final selected = snapshot.data;
        final destination = origin == null
            ? 'Choose a desktop in Sync.'
            : 'Backup desktop · $origin';
        final status = !loaded
            ? 'Checking this desktop’s preference…'
            : snapshot.hasError
            ? 'Could not read this desktop’s preference.'
            : origin != null && selected == null
            ? 'Save this desktop in Sync to change this preference.'
            : null;
        return SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Scheduled ledger backups'),
          subtitle: Text(
            [
              destination,
              'Allow backups of prepared copies of synced transactions older than three months during the Cairo window on an allowed network.',
              'Scheduled transfers aren’t available yet.',
              if (status != null) status,
            ].join('\n'),
          ),
          value: selected ?? false,
          onChanged: loaded && selected != null && !_saving ? _save : null,
        );
      },
    );
  }
}
