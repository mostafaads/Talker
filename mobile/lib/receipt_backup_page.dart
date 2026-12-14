import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'archive_client.dart';

class ReceiptBackupPage extends StatefulWidget {
  const ReceiptBackupPage({
    super.key,
    required this.channel,
    required this.id,
    required this.endpoint,
    required this.token,
  });

  final MethodChannel channel;
  final String id;
  final Uri? endpoint;
  final String token;

  @override
  State<ReceiptBackupPage> createState() => _ReceiptBackupPageState();
}

class _ReceiptBackupPageState extends State<ReceiptBackupPage> {
  bool _working = false;
  late Future<({bool mobile, bool pending, String? verified})> _status =
      _load();
  String? _message;

  Map<String, Object?> get _key => {
    'id': widget.id,
    'origin': widget.endpoint!.origin,
  };

  Future<({bool mobile, bool pending, String? verified})> _load() async {
    final channel = widget.channel;
    final mobile = await channel.invokeMethod<bool>('backupSettings') ?? false;
    final result = widget.endpoint == null
        ? null
        : await channel.invokeMapMethod<String, Object?>('backupStatus', _key);
    return (
      mobile: mobile,
      pending: result?['pending'] == true,
      verified: result?['verified'] as String?,
    );
  }

  Future<void> _update(Future<void> Function() action) async {
    if (_working) return;
    setState(() {
      _working = true;
      _message = null;
    });
    try {
      await action();
    } on ArchiveException catch (error) {
      _message = error.message;
    } on PlatformException catch (_) {
      _message = 'Could not save the backup state on this phone.';
    } on Exception {
      _message = 'Backup interrupted. The original is saved on this phone.';
    } finally {
      if (mounted) {
        final next = _load();
        setState(() {
          _status = next;
          _working = false;
        });
      }
    }
  }

  Future<void> _upload() => _update(() async {
    final channel = widget.channel;
    final client = ArchiveClient(
      endpoint: widget.endpoint!,
      token: widget.token,
      canTransfer: () async =>
          await channel.invokeMethod<bool>('backupNetworkAllowed') ?? false,
    );
    final source = (await channel.invokeMapMethod<String, Object?>(
      'backupPrepare',
      _key,
    ))!;
    final manifest = ArchiveManifest(
      source['transferId'] as String,
      widget.id,
      source['bytes'] as int,
      source['sha256'] as String,
    );
    final stamp = await client.upload(File(source['path'] as String), manifest);
    await channel.invokeMethod<void>('backupVerified', {
      ..._key,
      'verified': stamp.toIso8601String(),
    });
  });

  @override
  Widget build(BuildContext context) {
    final endpoint = widget.endpoint;
    return PopScope(
      canPop: !_working,
      child: Scaffold(
        appBar: AppBar(title: const Text('Receipt backup')),
        body: FutureBuilder(
          future: _status,
          builder: (context, snapshot) {
            final state = snapshot.data;
            if (snapshot.hasError) {
              return Center(
                child: OutlinedButton(
                  onPressed: () {
                    final next = _load();
                    setState(() {
                      _status = next;
                    });
                  },
                  child: const Text('Reload backup status'),
                ),
              );
            }
            if (state == null) {
              return const Center(child: CircularProgressIndicator());
            }
            return ListView(
              padding: const EdgeInsets.all(20),
              children: [
                if (endpoint == null || widget.token.isEmpty)
                  const Text(
                    'Enter an HTTPS desktop URL and sync token in Sync.',
                  )
                else
                  Text('Desktop · ${endpoint.authority}'),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Allow mobile data for backups'),
                  value: state.mobile,
                  onChanged: _working
                      ? null
                      : (allow) => _update(() async {
                          final saved = await widget.channel.invokeMethod<bool>(
                            'backupAllowData',
                            {'allow': allow},
                          );
                          if (saved != true) {
                            throw const ArchiveException(
                              'Could not save the network preference.',
                            );
                          }
                        }),
                ),
                if (_message case final String message) Text(message),
                if (state.verified != null)
                  const Text('Verified backup saved on this desktop.')
                else
                  FilledButton.icon(
                    onPressed:
                        _working || endpoint == null || widget.token.isEmpty
                        ? null
                        : _upload,
                    icon: const Icon(Icons.cloud_upload_outlined),
                    label: Text(
                      _working
                          ? 'Working…'
                          : state.pending
                          ? 'Resume backup'
                          : 'Back up this receipt',
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
