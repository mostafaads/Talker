import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart';
import 'ledger.dart';

const receiptChannel = MethodChannel('com.talkerapp.talker/receipts');

class ReceiptInboxView extends StatefulWidget {
  const ReceiptInboxView({super.key});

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

  @override
  Widget build(BuildContext context) {
    return FutureBuilder(
      future: _pending,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: OutlinedButton(
              onPressed: () => setState(() => _pending = _load()),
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
                    const SizedBox(height: 14),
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
                            ? '1 image awaiting review'
                            : '${items.length} images awaiting review',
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
                  path: items[index]['path'] as String?,
                  received: DateTime.fromMillisecondsSinceEpoch(
                    items[index]['receivedAt'] as int,
                    isUtc: true,
                  ),
                  bytes: items[index]['bytes'] as int,
                  fromCamera: items[index]['captureKind'] == 'camera_photo',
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
    required this.path,
    required this.received,
    required this.bytes,
    required this.fromCamera,
  });
  final String? path;
  final DateTime received;
  final int bytes;
  final bool fromCamera;

  @override
  Widget build(BuildContext context) {
    final image = path == null ? null : File(path!);
    final date = MaterialLocalizations.of(
      context,
    ).formatShortDate(cairoDay(received));
    final size = (bytes / 1024).ceil();
    final label = fromCamera ? 'Camera photo' : 'Shared image';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TalkerPanel(
        padding: EdgeInsets.zero,
        child: ListTile(
          leading: image == null
              ? const Icon(Icons.image_not_supported_outlined)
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
            image == null ? '$date · Image unavailable' : '$date · $size KB',
          ),
          trailing: image == null ? null : const Icon(Icons.chevron_right),
          onTap: image == null
              ? null
              : () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (context) => Scaffold(
                      appBar: AppBar(title: Text(label)),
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
