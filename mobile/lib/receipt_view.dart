import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart';
import 'archive_preferences_page.dart';
import 'ledger.dart';
import 'receipt_analysis_api.dart';
import 'receipt_analysis_page.dart';
import 'receipt_approval_page.dart';
import 'receipt_backup_page.dart';
import 'receipt_screening.dart';
import 'valu_plan_draft_page.dart';

const receiptChannel = MethodChannel('com.talkerapp.talker/receipts');

class ReceiptInboxView extends StatefulWidget {
  const ReceiptInboxView({
    super.key,
    this.analysisEndpoint,
    this.backupEndpoint,
    this.backupToken = '',
    this.expenses = const [],
    this.syncApprovals,
  });

  final Uri? analysisEndpoint;
  final Uri? backupEndpoint;
  final String backupToken;
  final List<LedgerEntry> expenses;
  final Future<void> Function()? syncApprovals;

  @override
  State<ReceiptInboxView> createState() => _ReceiptInboxViewState();
}

class _ReceiptInboxViewState extends State<ReceiptInboxView> {
  late var _pending = _load();
  Timer? _captureTimer;
  bool _busy = false;

  Future<
    ({
      List<Map<Object?, Object?>> items,
      bool photoWaiting,
      bool? captureActive,
      bool screenshotSession,
    })
  >
  _load() async {
    final items = (await receiptChannel.invokeListMethod<Map<Object?, Object?>>(
      'list',
    ))!;
    final photoWaiting =
        await receiptChannel.invokeMethod<bool>('pendingPhoto') ?? false;
    final session = await receiptChannel.invokeMapMethod<String, Object?>(
      'captureSessionStatus',
    );
    if (mounted) {
      _captureTimer?.cancel();
      final remaining = session?['remainingMs'] as int?;
      if (remaining != null && remaining > 0) {
        _captureTimer = Timer(Duration(milliseconds: remaining), _reload);
      }
    }
    return (
      items: items,
      photoWaiting: photoWaiting,
      captureActive: session?['active'] as bool?,
      screenshotSession: session?['screenshot'] == true,
    );
  }

  void _reload() {
    if (!mounted) return;
    final next = _load();
    setState(() {
      _pending = next;
    });
  }

  @override
  void dispose() {
    _captureTimer?.cancel();
    super.dispose();
  }

  Future<void> _stopCapture({required bool showOff}) async {
    try {
      await receiptChannel.invokeMethod<void>('stopCaptureSession', {
        'showOff': showOff,
      });
      _reload();
    } on PlatformException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not stop the receipt session')),
        );
      }
    }
  }

  Future<void> _editPhoto(String id, String action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await receiptChannel.invokeMethod<void>('editReceiptSessionPhoto', {
        'id': id,
        'action': action,
      });
      _reload();
    } on PlatformException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save the photo edit')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _reviewSessionText(String session, List<_CaptureRow> items) {
    final selected = items
        .where(
          (row) =>
              row.item['sessionId'] == session &&
              row.item['receiptExcluded'] != true,
        )
        .toList();
    if (selected.isEmpty ||
        selected.length > ReceiptAnalysisApi.maxSegments ||
        selected.any((row) => row.item['path'] == null)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Choose up to 12 included photos with local copies.'),
        ),
      );
      return;
    }
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ReceiptAnalysisPage(
          channel: receiptChannel,
          session: session,
          source: selected.first.item['captureKind'] == 'screenshot'
              ? 'screenshot'
              : 'camera_photo',
          photos: [
            for (final row in selected)
              (
                id: row.item['id'] as String,
                view: row.item['receiptView'] as String? ?? 'auto',
              ),
          ],
          endpoint: widget.analysisEndpoint,
          token: widget.backupToken,
        ),
      ),
    );
  }

  Future<void> _cameraAction(bool retry) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await receiptChannel.invokeMethod<void>(
        retry ? 'retryPhoto' : 'takePhoto',
      );
      _reload();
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

  Future<void> _screenshotAction(bool active) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await receiptChannel.invokeMethod<void>(
        active ? 'addSessionScreenshot' : 'startScreenshotSession',
      );
    } on PlatformException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not open the screenshot session'),
          ),
        );
      }
    } finally {
      if (mounted) {
        _reload();
        setState(() => _busy = false);
      }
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
              onPressed: _reload,
              child: const Text('Retry loading receipt review'),
            ),
          );
        }
        final inbox = snapshot.data;
        if (inbox == null) {
          return const Center(child: CircularProgressIndicator());
        }
        final items = _captureOrder(inbox.items);
        final captureActive = inbox.captureActive;
        final screenshotActive =
            inbox.screenshotSession && captureActive == true;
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
                    if (captureActive != null)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Dismissible(
                          key: ValueKey(captureActive),
                          direction: DismissDirection.startToEnd,
                          confirmDismiss: (_) async {
                            await _stopCapture(showOff: false);
                            return false;
                          },
                          child: ActionChip(
                            avatar: Icon(
                              captureActive ? Icons.check : Icons.stop_outlined,
                              color: captureActive
                                  ? Colors.green.shade700
                                  : Colors.red.shade700,
                            ),
                            label: Text(
                              inbox.screenshotSession
                                  ? captureActive
                                        ? 'Screenshot session active'
                                        : 'Screenshot session off'
                                  : captureActive
                                  ? 'Talker active'
                                  : 'Talker off',
                            ),
                            onPressed: captureActive
                                ? () => _stopCapture(showOff: true)
                                : null,
                          ),
                        ),
                      ),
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
                              : captureActive == true && !screenshotActive
                              ? 'Take next receipt photo'
                              : 'Take receipt photo',
                        ),
                      ),
                    ),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _busy
                            ? null
                            : () => _screenshotAction(screenshotActive),
                        icon: const Icon(Icons.screenshot_outlined),
                        label: Text(
                          screenshotActive
                              ? 'Add screenshot'
                              : 'Start screenshot session',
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
                            : () => Navigator.of(context).push<void>(
                                MaterialPageRoute(
                                  builder: (_) => ArchivePreferencesPage(
                                    channel: receiptChannel,
                                    origin: widget.backupEndpoint?.origin,
                                    desktopToken: widget.backupToken,
                                  ),
                                ),
                              ),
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
                itemBuilder: (context, index) {
                  final row = items[index];
                  final item = row.item;
                  final isScreenshot = item['captureKind'] == 'screenshot';
                  return Column(
                    key: ValueKey(item['id']),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (row.sessionCount case final count?)
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Text(
                                isScreenshot
                                    ? 'Screenshot session · $count ${count == 1 ? 'image' : 'images'}'
                                    : count == 1
                                    ? 'Receipt session · 1 photo'
                                    : 'Receipt session · $count photos',
                                style: text.titleSmall,
                              ),
                            ),
                            if (row.canReview)
                              TextButton(
                                onPressed: _busy
                                    ? null
                                    : () => _reviewSessionText(
                                        item['sessionId'] as String,
                                        items,
                                      ),
                                child: const Text('Review text for desktop'),
                              ),
                          ],
                        ),
                      _ReceiptTile(
                        id: item['id'] as String,
                        path: item['path'] as String?,
                        backupEndpoint: widget.backupEndpoint,
                        backupToken: widget.backupToken,
                        expenses: widget.expenses,
                        syncApprovals: widget.syncApprovals,
                        received: DateTime.fromMillisecondsSinceEpoch(
                          item['receivedAt'] as int,
                          isUtc: true,
                        ),
                        bytes: item['bytes'] as int,
                        captureKind: item['captureKind'] as String?,
                        segmentNumber: row.position,
                        receiptView: item['receiptView'] as String?,
                        excluded: item['receiptExcluded'] == true,
                        onEdit: row.position == null || _busy
                            ? null
                            : (action) =>
                                  _editPhoto(item['id'] as String, action),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

typedef _CaptureRow = ({
  Map<Object?, Object?> item,
  int? sessionCount,
  int? position,
  bool canReview,
});

List<_CaptureRow> _captureOrder(List<Map<Object?, Object?>> items) {
  final sessions = <String, List<Map<Object?, Object?>>>{};
  for (final item in items) {
    if (item['sessionId'] case final String id) {
      (sessions[id] ??= []).add(item);
    }
  }
  final rows = <_CaptureRow>[];
  for (final item in items) {
    final id = item['sessionId'] as String?;
    if (id == null) {
      rows.add((
        item: item,
        sessionCount: null,
        position: null,
        canReview: false,
      ));
    } else if (sessions.remove(id) case final group?) {
      group.sort(
        (a, b) =>
            (a['segmentNumber'] as int).compareTo(b['segmentNumber'] as int),
      );
      for (var index = 0; index < group.length; index++) {
        rows.add((
          item: group[index],
          sessionCount: index == 0 ? group.length : null,
          position: index + 1,
          canReview:
              index == 0 &&
              group.any(
                (item) =>
                    item['path'] != null && item['receiptExcluded'] != true,
              ),
        ));
      }
    }
  }
  return rows;
}

class _ReceiptTile extends StatelessWidget {
  const _ReceiptTile({
    required this.id,
    required this.path,
    required this.received,
    required this.bytes,
    required this.captureKind,
    required this.segmentNumber,
    required this.receiptView,
    required this.excluded,
    required this.onEdit,
    required this.backupEndpoint,
    required this.backupToken,
    required this.expenses,
    required this.syncApprovals,
  });
  final String id;
  final String? path;
  final DateTime received;
  final int bytes;
  final String? captureKind;
  final int? segmentNumber;
  final String? receiptView;
  final bool excluded;
  final ValueChanged<String>? onEdit;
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
      'camera_photo' when segmentNumber != null =>
        'Receipt photo $segmentNumber',
      'camera_photo' => 'Camera photo',
      'screenshot' when segmentNumber != null => 'Screenshot $segmentNumber',
      'screenshot' => 'Screenshot',
      _ => 'Shared image',
    };
    final notes = [
      date,
      image == null ? 'Image unavailable' : '$size KB',
      if (receiptView == 'wide') 'Wide view',
      if (receiptView == 'close') 'Close-up',
      if (excluded) 'Excluded from receipt analysis',
    ];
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
          subtitle: Text(notes.join(' · ')),
          trailing: segmentNumber == null
              ? (image == null ? null : const Icon(Icons.chevron_right))
              : PopupMenuButton<String>(
                  enabled: onEdit != null,
                  tooltip: 'Edit $label',
                  onSelected: onEdit,
                  itemBuilder: (context) => [
                    const PopupMenuItem(
                      value: 'wide',
                      child: Text('Label as wide view'),
                    ),
                    const PopupMenuItem(
                      value: 'close',
                      child: Text('Label as close-up'),
                    ),
                    PopupMenuItem(
                      value: excluded ? 'include' : 'exclude',
                      child: Text(
                        excluded
                            ? 'Include again'
                            : 'Exclude from this receipt',
                      ),
                    ),
                    if (segmentNumber! > 1)
                      const PopupMenuItem(
                        value: 'split',
                        child: Text('Start another receipt here'),
                      ),
                  ],
                ),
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
                                  token: backupToken,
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
                              builder: (_) => _ReceiptText(
                                id: id,
                                canDraftValuPlan:
                                    captureKind == 'manual_share' ||
                                    captureKind == 'screenshot',
                              ),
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
  const _ReceiptText({required this.id, required this.canDraftValuPlan});

  final String id;
  final bool canDraftValuPlan;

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
  late Future<({String text, bool likelyReceipt})> _reading = _read(_language);

  Future<({String text, bool likelyReceipt})> _read(String language) async {
    final text =
        await receiptChannel.invokeMethod<String>('readReceiptText', {
          'id': widget.id,
          'language': language,
        }) ??
        '';
    return (text: text, likelyReceipt: looksLikeReceipt(text));
  }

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
      body: FutureBuilder(
        future: _reading,
        builder: (context, snapshot) {
          final reading = snapshot.connectionState != ConnectionState.done;
          final extracted = snapshot.data?.text ?? '';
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
                            Text(
                              snapshot.data?.likelyReceipt == true
                                  ? 'Likely a receipt'
                                  : 'Needs receipt review',
                            ),
                            const SizedBox(height: 12),
                            SelectableText(extracted),
                          ],
                        ),
                ),
              if (!reading && !snapshot.hasError && widget.canDraftValuPlan)
                OutlinedButton(
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => ValuPlanDraftPage(
                        channel: receiptChannel,
                        evidenceId: widget.id,
                        extractedText: extracted,
                      ),
                    ),
                  ),
                  child: const Text('Draft installment schedule'),
                ),
            ],
          );
        },
      ),
    );
  }
}
