import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ledger.dart';
import 'ledger_export_api.dart';

const ledgerExportChannel = MethodChannel('com.talkerapp.talker/export');

class LedgerExportPage extends StatefulWidget {
  const LedgerExportPage({
    super.key,
    required this.endpoint,
    required this.token,
    required this.initialRange,
  });

  final Uri? endpoint;
  final String token;
  final SpendingRange initialRange;

  @override
  State<LedgerExportPage> createState() => _LedgerExportPageState();
}

class _LedgerExportPageState extends State<LedgerExportPage> {
  late SpendingRange _range = widget.initialRange;
  LedgerExportFormat _format = LedgerExportFormat.csv;
  bool _busy = false;
  String? _message;

  Future<void> _pickRange() async {
    final today = cairoDay(DateTime.now());
    final initialEnd = _range.end.isAfter(today) ? today : _range.end;
    final result = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: today,
      currentDate: today,
      initialDateRange: DateTimeRange(start: _range.start, end: initialEnd),
    );
    if (result != null && mounted) {
      setState(() => _range = SpendingRange(result.start, result.end));
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    File? temporary;
    try {
      final endpoint = widget.endpoint;
      if (endpoint == null) {
        throw const LedgerExportException(
          'Set the desktop URL and sync token in Sync.',
        );
      }
      final api = LedgerExportApi(endpoint, widget.token, debug: kDebugMode);
      final path = (await ledgerExportChannel.invokeMethod<String>('prepare'))!;
      temporary = File(path);
      await api.download(_range, _format, temporary);
      final saved = await ledgerExportChannel.invokeMethod<bool>('save', {
        'path': path,
        'name': _format.filename(_range),
      });
      _message = saved == true ? 'Export saved.' : 'Save canceled.';
    } on LedgerExportException catch (error) {
      _message = error.message;
    } on PlatformException {
      _message = 'Could not save to the selected location.';
    } on Exception {
      _message = 'Could not download the ledger export. Try again.';
    } finally {
      try {
        await temporary?.delete();
      } on FileSystemException {
        // The Android cache removes abandoned temp files on the next export.
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dates = MaterialLocalizations.of(context);
    final start = dates.formatShortDate(_range.start);
    final end = dates.formatShortDate(_range.end);
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Export ledger')),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            OutlinedButton.icon(
              onPressed: _busy ? null : _pickRange,
              icon: const Icon(Icons.calendar_today_outlined),
              label: Text(start == end ? start : '$start – $end'),
            ),
            const Text('Dates use Cairo time.'),
            const SizedBox(height: 14),
            DropdownButtonFormField<LedgerExportFormat>(
              initialValue: _format,
              decoration: const InputDecoration(labelText: 'File format'),
              items: [
                for (final type in LedgerExportFormat.values)
                  DropdownMenuItem(value: type, child: Text(type.label)),
              ],
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _format = value!),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: _busy ? null : _save,
              icon: const Icon(Icons.file_download_outlined),
              label: Text(_busy ? 'Preparing export…' : 'Save export'),
            ),
            if (_message case final String message) Text(message),
          ],
        ),
      ),
    );
  }
}
