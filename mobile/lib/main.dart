import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'sync.dart';

void main() => runApp(const TalkerApp(outbox: AndroidOutbox()));

class TalkerApp extends StatelessWidget {
  const TalkerApp({super.key, required this.outbox});
  final Outbox outbox;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Talker',
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff236050)),
    ),
    home: Dashboard(outbox: outbox),
  );
}

class Dashboard extends StatefulWidget {
  const Dashboard({super.key, required this.outbox});
  final Outbox outbox;

  @override
  State<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<Dashboard> with WidgetsBindingObserver {
  final _form = GlobalKey<FormState>();
  final _merchant = TextEditingController();
  final _amount = TextEditingController();
  final _token = TextEditingController();
  final _desktop = TextEditingController(
    text: kDebugMode ? 'http://127.0.0.1:8765' : '',
  );
  late final DesktopSync _sync = DesktopSync(widget.outbox);
  late final Timer _timer;
  QueueStatus? _status;
  String _connection = 'Checking desktop';
  bool _saving = false;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_check());
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(_check());
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_check());
  }

  Future<void> _refresh() async {
    final status = await widget.outbox.status();
    if (mounted) setState(() => _status = status);
  }

  Future<void> _check() async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      await _refresh();
      final endpoint = desktopEndpoint(_desktop.text, debug: kDebugMode);
      final token = _token.text.trim();
      final connection = endpoint == null
          ? 'Enter a valid HTTPS desktop URL'
          : token.isNotEmpty && !RegExp(r'^[!-~]{32,}$').hasMatch(token)
          ? 'Enter the desktop sync token'
          : await _sync.run(endpoint, token);
      if (mounted) setState(() => _connection = connection);
      await _refresh();
    } catch (_) {
      if (mounted) {
        setState(() => _connection = 'Could not read or update the sync queue');
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final merchant = _merchant.text.trim();
    final amount = parseEgp(_amount.text)!;
    setState(() => _saving = true);
    try {
      await widget.outbox.enqueue(merchant, amount);
    } catch (_) {
      if (mounted) _message('Could not save the expense. Try again.');
      return;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    if (!mounted) return;
    _merchant.clear();
    _amount.clear();
    _message('Expense saved on this phone');
    try {
      await _refresh();
    } catch (_) {
      if (mounted) _message('Could not refresh the sync queue');
    }
    if (mounted) unawaited(_check());
  }

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer.cancel();
    _merchant.dispose();
    _amount.dispose();
    _desktop.dispose();
    _token.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final lastSync = status?.lastSync;
    final heading = Theme.of(context).textTheme.titleLarge;
    return Scaffold(
      appBar: AppBar(title: const Text('Talker')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text('Sync status', style: heading),
              const SizedBox(height: 8),
              Text(_connection),
              Text('Queued expenses: ${status?.queued ?? '—'}'),
              Text('Blocked expenses: ${status?.blocked ?? '—'}'),
              Text('Queue storage: ${status?.bytes ?? '—'} bytes'),
              Text(
                'Last sync: ${lastSync == null ? '—' : DateTime.fromMillisecondsSinceEpoch(lastSync).toLocal().toString().substring(0, 16)}',
              ),
              if (status?.error case final String error) Text(error),
              const SizedBox(height: 24),
              Text('Cash expense', style: heading),
              Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextFormField(
                      controller: _merchant,
                      enabled: !_saving,
                      decoration: const InputDecoration(labelText: 'Merchant'),
                      maxLength: 120,
                      validator: (value) {
                        final trimmed = value?.trim() ?? '';
                        return trimmed.isEmpty ||
                                RegExp(r'[\x00-\x1f]').hasMatch(trimmed)
                            ? 'Enter a merchant name'
                            : null;
                      },
                    ),
                    TextFormField(
                      controller: _amount,
                      enabled: !_saving,
                      decoration: const InputDecoration(
                        labelText: 'Amount (EGP)',
                      ),
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      validator: (value) => parseEgp(value ?? '') == null
                          ? 'Enter a positive amount with up to two decimal places'
                          : null,
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: _saving ? null : _save,
                      child: const Text('Save expense'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              Text('Desktop connection', style: heading),
              TextField(
                controller: _desktop,
                autocorrect: false,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(labelText: 'Desktop URL'),
              ),
              TextField(
                controller: _token,
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                decoration: const InputDecoration(labelText: 'Sync token'),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: _checking ? null : _check,
                child: Text(_checking ? 'Checking…' : 'Sync now'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
