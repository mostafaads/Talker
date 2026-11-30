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
  late Future<List<Map<Object?, Object?>>> _pending = _load();

  Future<List<Map<Object?, Object?>>> _load() async =>
      (await receiptChannel.invokeListMethod<Map<Object?, Object?>>('list'))!;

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
        final items = snapshot.data;
        if (items == null) {
          return const Center(child: CircularProgressIndicator());
        }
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
                    const SizedBox(height: 8),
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
  });
  final String? path;
  final DateTime received;
  final int bytes;

  @override
  Widget build(BuildContext context) {
    final image = path == null ? null : File(path!);
    final date = MaterialLocalizations.of(
      context,
    ).formatShortDate(cairoDay(received));
    final size = (bytes / 1024).ceil();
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
          title: const Text('Shared image'),
          subtitle: Text(
            image == null ? '$date · Image unavailable' : '$date · $size KB',
          ),
          trailing: image == null ? null : const Icon(Icons.chevron_right),
          onTap: image == null
              ? null
              : () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (context) => Scaffold(
                      appBar: AppBar(title: const Text('Shared image')),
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
