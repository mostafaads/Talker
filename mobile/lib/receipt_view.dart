import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart';
import 'archive_preferences_page.dart';
import 'ledger.dart';
import 'receipt_approval_page.dart';
import 'receipt_backup_page.dart';

const receiptChannel = MethodChannel('com.talkerapp.talker/receipts');

class ReceiptInboxView extends StatefulWidget {
  const ReceiptInboxView({
    super.key,
    this.backupEndpoint,
    this.backupToken = '',
    this.expenses = const [],
    this.syncApprovals,
  });

  final Uri? backupEndpoint;
  final String backupToken;
  final List<LedgerEntry> expenses;
  final Future<void> Function()? syncApprovals;

  @override
  State<ReceiptInboxView> createState() => _ReceiptInboxViewState();
}

class _ReceiptInboxViewState extends State<ReceiptInboxView> {
  late Future<({List<Map<Object?, Object?>> items, bool photoWaiting})>
  _pending = _load();
  bool _busy = false;

  Future<({List<Map<Object?, Object?>> items, bool photoWaiting})>
  _load() async {
    final items = (await receiptChannel.invokeListMethod<Map<Object?, Object?>>(
      'list',
    ))!;
    final photoWaiting =
        await receiptChannel.invokeMethod<bool>('pendingPhoto') ?? false;
    return (items: items, photoWaiting: photoWaiting);
  }

  Future<void> _cameraAction(bool retry) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await receiptChannel.invokeMethod<void>(
        retry ? 'retryPhoto' : 'takePhoto',
      );
    } on PlatformException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open the receipt camera')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _chooseImage() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final kind = await showModalBottomSheet<String>(
        context: context,
        builder: (context) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.photo_outlined),
                title: const Text('Receipt photo'),
                onTap: () => Navigator.pop(context, 'camera_photo'),
              ),
              ListTile(
                leading: const Icon(Icons.screenshot_outlined),
                title: const Text('Screenshot'),
                onTap: () => Navigator.pop(context, 'screenshot'),
              ),
            ],
          ),
        ),
      );
      if (kind != null && mounted) {
        await receiptChannel.invokeMethod<void>('pickReceiptImage', {
          'captureKind': kind,
        });
      }
    } on PlatformException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open the image picker')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder(
      future: _pending,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: OutlinedButton(
              onPressed: () {
                final next = _load();
                setState(() {
                  _pending = next;
                });
              },
              child: const Text('Retry loading receipt review'),
            ),
          );
        }
        final inbox = snapshot.data;
        if (inbox == null) {
          return const Center(child: CircularProgressIndicator());
        }
        final items = inbox.items;
        final text = Theme.of(context).textTheme;
        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Receipt review', style: text.headlineMedium),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _busy
                            ? null
                            : () => _cameraAction(inbox.photoWaiting),
                        icon: Icon(
                          inbox.photoWaiting
                              ? Icons.refresh
                              : Icons.photo_camera_outlined,
                        ),
                        label: Text(
                          inbox.photoWaiting
                              ? 'Retry saved photo'
                              : 'Take receipt photo',
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _busy ? null : _chooseImage,
                        icon: const Icon(Icons.photo_library_outlined),
                        label: const Text('Choose existing image'),
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: _busy
                            ? null
                            : () async {
                                await Navigator.of(context).push<void>(
                                  MaterialPageRoute(
                                    builder: (_) => ArchivePreferencesPage(
                                      channel: receiptChannel,
                                      origin: widget.backupEndpoint?.origin,
                                    ),
                                  ),
                                );
                                if (mounted) {
                                  final refreshed = _load();
                                  setState(() {
                                    _pending = refreshed;
                                  });
                                }
                              },
                        child: const Text('Archive settings'),
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (items.isEmpty)
                      const TalkerPanel(
                        child: Row(
                          children: [
                            Icon(
                              Icons.add_photo_alternate_outlined,
                              color: jade,
                            ),
                            SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'Open an image in Gallery, tap Share, and choose Talker.',
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      Text(
                        items.length == 1
                            ? '1 receipt'
                            : '${items.length} receipts',
                      ),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              sliver: SliverList.builder(
                itemCount: items.length,
                itemBuilder: (context, index) => _ReceiptTile(
                  key: ValueKey(items[index]['id']),
                  id: items[index]['id'] as String,
                  path: items[index]['path'] as String?,
                  usbArchived: items[index]['usbArchived'] == true,
                  backupEndpoint: widget.backupEndpoint,
                  backupToken: widget.backupToken,
                  expenses: widget.expenses,
                  syncApprovals: widget.syncApprovals,
                  received: DateTime.fromMillisecondsSinceEpoch(
                    items[index]['receivedAt'] as int,
                    isUtc: true,
                  ),
                  bytes: items[index]['bytes'] as int,
                  captureKind: items[index]['captureKind'] as String?,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ReceiptTile extends StatelessWidget {
  const _ReceiptTile({
    super.key,
    required this.id,
    required this.path,
    required this.usbArchived,
    required this.received,
    required this.bytes,
    required this.captureKind,
    required this.backupEndpoint,
    required this.backupToken,
    required this.expenses,
    required this.syncApprovals,
  });
  final String id;
  final String? path;
  final bool usbArchived;
  final DateTime received;
  final int bytes;
  final String? captureKind;
  final Uri? backupEndpoint;
  final String backupToken;
  final List<LedgerEntry> expenses;
  final Future<void> Function()? syncApprovals;

  @override
  Widget build(BuildContext context) {
    final image = path == null ? null : File(path!);
    final date = MaterialLocalizations.of(
      context,
    ).formatShortDate(cairoDay(received));
    final size = (bytes / 1024).ceil();
    final label = switch (captureKind) {
      'camera_photo' => 'Camera photo',
      'screenshot' => 'Screenshot',
      _ => 'Shared image',
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TalkerPanel(
        padding: EdgeInsets.zero,
        child: ListTile(
          leading: image == null
              ? Icon(
                  usbArchived
                      ? Icons.inventory_2_outlined
                      : Icons.image_not_supported_outlined,
                )
              : ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.file(
                    image,
                    width: 48,
                    height: 48,
                    cacheWidth: 160,
                    fit: BoxFit.cover,
                    excludeFromSemantics: true,
                    errorBuilder: (_, _, _) =>
                        const Icon(Icons.broken_image_outlined),
                  ),
                ),
          title: Text(label),
          subtitle: Text(
            image != null
                ? '$date · $size KB'
                : usbArchived
                ? '$date · Archived on desktop'
                : '$date · Image unavailable',
          ),
          trailing: image == null ? null : const Icon(Icons.chevron_right),
          onTap: image == null
              ? null
              : () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (context) => Scaffold(
                      appBar: AppBar(
                        title: Text(label),
                        actions: [
                          IconButton(
                            icon: const Icon(Icons.fact_check_outlined),
                            tooltip: 'Approve receipt',
                            onPressed: () => Navigator.of(context).push<void>(
                              MaterialPageRoute(
                                builder: (_) => ReceiptApprovalPage(
                                  channel: receiptChannel,
                                  evidenceId: id,
                                  endpoint: backupEndpoint,
                                  expenses: expenses,
                                  onSaved: syncApprovals ?? () async {},
                                ),
                              ),
                            ),
                          ),

                          IconButton(
                            icon: const Icon(Icons.cloud_upload_outlined),
                            tooltip: 'Back up receipt',
                            onPressed: () => Navigator.of(context).push<void>(
                              MaterialPageRoute(
                                builder: (_) => ReceiptBackupPage(
                                  channel: receiptChannel,
                                  id: id,
                                  endpoint: backupEndpoint,
                                  token: backupToken,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      bottomNavigationBar: SafeArea(
                        minimum: const EdgeInsets.all(20),
                        child: FilledButton.icon(
                          onPressed: () => Navigator.of(context).push<void>(
                            MaterialPageRoute(
                              builder: (_) => _ReceiptText(id: id),
                            ),
                          ),
                          icon: const Icon(Icons.document_scanner_outlined),
                          label: const Text('Read text'),
                        ),
                      ),
                      body: Center(
                        child: InteractiveViewer(
                          child: Image.file(
                            image,
                            cacheWidth: 1600,
                            fit: BoxFit.contain,
                            semanticLabel: 'Image awaiting receipt review',
                            errorBuilder: (_, _, _) =>
                                const Text('Could not open this image'),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

class _ReceiptText extends StatefulWidget {
  const _ReceiptText({required this.id});

  final String id;

  @override
  State<_ReceiptText> createState() => _ReceiptTextState();
}

class _ReceiptTextState extends State<_ReceiptText> {
  static const _languages = {
    'mixed': 'English + Arabic',
    'arabic': 'Arabic only',
    'english': 'English only',
  };
  String _language = 'mixed';
  late Future<String> _reading = _read(_language);

  Future<String> _read(String language) async =>
      await receiptChannel.invokeMethod<String>('readReceiptText', {
        'id': widget.id,
        'language': language,
      }) ??
      '';

  void _readAgain(String language) {
    final next = _read(language);
    setState(() {
      _language = language;
      _reading = next;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Receipt text')),
      body: FutureBuilder<String>(
        future: _reading,
        builder: (context, snapshot) {
          final reading = snapshot.connectionState != ConnectionState.done;
          final extracted = snapshot.data ?? '';
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
            children: [
              DropdownButtonFormField<String>(
                initialValue: _language,
                decoration: const InputDecoration(
                  labelText: 'Recognition language',
                ),
                items: [
                  for (final choice in _languages.entries)
                    DropdownMenuItem(
                      value: choice.key,
                      child: Text(choice.value),
                    ),
                ],
                onChanged: reading
                    ? null
                    : (value) {
                        if (value != null && value != _language) {
                          _readAgain(value);
                        }
                      },
              ),
              const SizedBox(height: 14),
              if (reading)
                const Center(
                  child: CircularProgressIndicator(
                    semanticsLabel: 'Reading receipt text on this phone',
                  ),
                )
              else if (snapshot.hasError)
                OutlinedButton(
                  onPressed: () => _readAgain(_language),
                  child: const Text('Retry reading text'),
                )
              else
                TalkerPanel(
                  child: extracted.isEmpty
                      ? const Text(
                          'No readable text found. Try a clearer photo.',
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Check the text against the receipt.'),
                            const SizedBox(height: 12),
                            SelectableText(extracted),
                          ],
                        ),
                ),
            ],
          );
        },
      ),
    );
  }
}
