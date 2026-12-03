import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'archive_retention.dart';
import 'usb_archive_receipt.dart';
import 'usb_desktop_identity.dart';

class ArchivePreferencesPage extends StatefulWidget {
  const ArchivePreferencesPage({super.key, required this.channel, this.origin});

  final MethodChannel channel;
  final String? origin;

  @override
  State<ArchivePreferencesPage> createState() => _ArchivePreferencesPageState();
}

class _ArchivePreferencesPageState extends State<ArchivePreferencesPage> {
  late Future<ArchiveTransferPreferences?> _preferences = _load();
  late Future<int?> _eligible = _countEligibleReceipts();
  late Future<String?> _desktopFingerprint = _loadDesktopFingerprint();
  late Future<UsbArchiveBatch?> _savedReturn = _loadSavedReturn();
  bool _saving = false;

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
          _savedReturn = Future.value(batch);
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Verified ${batch.members.length} desktop confirmations.',
            ),
          ),
        );
      }
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not verify the complete return folder.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<UsbArchiveBatch?> _loadSavedReturn() async {
    final origin = widget.origin;
    if (origin == null) return null;
    final data = await widget.channel.invokeMapMethod<String, Object?>(
      'loadUsbSavedReturn',
      {'origin': origin},
    );
    return data == null ? null : _verifiedBatch(data);
  }

  Future<void> _removeLocalCopies(UsbArchiveBatch batch) async {
    final origin = widget.origin;
    if (_saving || origin == null) return;
    setState(() => _saving = true);
    try {
      final count = batch.members.length;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Remove phone copies?'),
          content: Text(
            'Remove $count verified receipt photos from Talker on this phone. '
            'The desktop archive and the receipt records will stay available.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Remove from phone'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final removed = await widget.channel.invokeMethod<int>(
        'removeConfirmedUsbCopies',
        {'origin': origin, 'batchId': batch.id},
      );
      if (removed != count) {
        throw PlatformException(code: 'USB_CLEANUP');
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              removed == 1
                  ? 'Removed 1 archived phone copy'
                  : 'Removed $removed archived phone copies',
            ),
          ),
        );
      }
    } on PlatformException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not finish removing local copies'),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _eligible = _countEligibleReceipts();
          _savedReturn = _loadSavedReturn();
        });
      }
    }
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

  Future<void> _prepareUsbFolder() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final folder = await widget.channel.invokeMethod<String>(
        'prepareUsbArchive',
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
                    final batch = snapshot.data;
                    if (batch == null) return const SizedBox.shrink();
                    final count = batch.members.length;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          count == 1
                              ? '1 desktop receipt verified'
                              : '$count desktop receipts verified',
                        ),
                        OutlinedButton.icon(
                          onPressed: _saving
                              ? null
                              : () => _removeLocalCopies(batch),
                          icon: const Icon(Icons.delete_outline),
                          label: const Text('Remove verified phone copies'),
                        ),
                      ],
                    );
                  },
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
