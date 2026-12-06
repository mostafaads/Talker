import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_theme.dart';
import 'bank_alert_review_page.dart';
import 'cash_flow_page.dart';
import 'category_review_page.dart';
import 'category_tree_api.dart';
import 'category_tree_page.dart';
import 'ledger.dart';
import 'ledger_export_page.dart';
import 'receipt_approval_sync.dart';
import 'receipt_view.dart';
import 'safety_net.dart';
import 'spending_view.dart';
import 'sync.dart';

void main() => runApp(const TalkerApp(outbox: AndroidOutbox()));

class TalkerApp extends StatelessWidget {
  const TalkerApp({super.key, required this.outbox});
  final Outbox outbox;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Talker',
    debugShowCheckedModeBanner: false,
    theme: talkerTheme(),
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
  final _token = TextEditingController();
  final _desktop = TextEditingController(
    text: kDebugMode ? 'http://127.0.0.1:8765' : '',
  );
  final _cashFlowRevision = ValueNotifier(0);
  late final _cashFlow = AndroidCashFlow(
    onStatementChanged: () {
      if (mounted) _cashFlowRevision.value++;
    },
  );
  late final DesktopSync _sync = DesktopSync(
    widget.outbox,
    cashFlow: widget.outbox is AndroidOutbox ? _cashFlow : null,
    income: widget.outbox is AndroidOutbox ? _cashFlow : null,
  );
  late final Timer _timer;
  QueueStatus? _status;
  List<LedgerEntry>? _entries;
  String _connection = 'Checking desktop';
  bool _checking = false;
  bool _localError = false;
  int _tab = 0;
  int _receiptRevision = 0;
  String? _category;
  SpendingPeriod _period = SpendingPeriod.month;
  SpendingRange? _customRange;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    receiptChannel.setMethodCallHandler((call) async {
      if (call.method == 'inboxChanged' && mounted) {
        setState(() {
          _receiptRevision++;
          _tab = 2;
        });
      }
    });
    unawaited(_openInitialReceipt());
    unawaited(_restoreDesktop());
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(_check());
      }
    });
  }

  Future<void> _restoreDesktop() async {
    final initial = _desktop.text;
    if (widget.outbox case final AndroidOutbox outbox) {
      try {
        final saved = await outbox.desktopOrigin();
        final endpoint = desktopEndpoint(saved ?? '', debug: kDebugMode);
        if (mounted && endpoint != null && _desktop.text == initial) {
          _desktop.text = endpoint.origin;
        }
      } on PlatformException {
        // Leave the connection field available if local settings cannot be read.
      }
    }
    await _check();
  }

  Future<void> _saveDesktopAndSync() async {
    final endpoint = desktopEndpoint(_desktop.text, debug: kDebugMode);
    if (widget.outbox case final AndroidOutbox outbox when endpoint != null) {
      try {
        await outbox.saveDesktopOrigin(endpoint.origin);
      } on PlatformException {
        // Allow manual sync even if the URL cannot be saved.
      }
    }
    await _check();
  }

  void _openCategoryTree() {
    final endpoint = desktopEndpoint(_desktop.text, debug: kDebugMode);
    final token = _token.text.trim();
    if (endpoint == null || !RegExp(r'^[!-~]{32,}$').hasMatch(token)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Set the desktop URL and sync token first.'),
        ),
      );
      return;
    }
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CategoryTreePage(
          api: CategoryTreeApi(endpoint, token, debug: kDebugMode),
          newId: () async =>
              (await AndroidOutbox.channel.invokeMethod<String>('bankId'))!,
        ),
      ),
    );
  }

  Future<void> _openInitialReceipt() async {
    try {
      final shared =
          await receiptChannel.invokeMethod<bool>('openedFromShare') ?? false;
      if (shared && mounted) setState(() => _tab = 2);
    } on MissingPluginException {
      // The Android share channel is unavailable on other platforms.
    } on PlatformException {
      // The inbox remains accessible from the navigation bar.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_check());
  }

  Future<void> _refresh() async {
    try {
      final status = await widget.outbox.status();
      final entries = await widget.outbox.ledger();
      if (mounted) {
        setState(() {
          _status = status;
          _entries = entries;
          _localError = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _localError = true);
    }
  }

  Future<void> _check() async {
    if (_checking || !mounted) return;
    setState(() => _checking = true);
    try {
      await _refresh();
      if (!mounted) return;
      final endpoint = desktopEndpoint(_desktop.text, debug: kDebugMode);
      final token = _token.text.trim();
      final connection = endpoint == null
          ? 'Enter a valid HTTPS desktop URL'
          : token.isNotEmpty && !RegExp(r'^[!-~]{32,}$').hasMatch(token)
          ? 'Enter the desktop sync token'
          : await _sync.run(endpoint, token);
      if (endpoint?.scheme == 'https' && widget.outbox is AndroidOutbox) {
        await const ReceiptApprovalSync(receiptChannel).run(endpoint!, token);
      }
      if (mounted) setState(() => _connection = connection);
      await _refresh();
    } catch (_) {
      if (mounted) setState(() => _connection = 'Could not update sync status');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _addExpense() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => AddExpense(outbox: widget.outbox)),
    );
    if (saved != true || !mounted) return;
    await _refresh();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Expense saved on this phone')),
    );
    unawaited(_check());
  }

  Future<void> _selectPeriod(SpendingPeriod period) async {
    if (period != SpendingPeriod.custom) {
      setState(() => _period = period);
      return;
    }
    final today = cairoDay(DateTime.now());
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: today,
      currentDate: today,
      initialDateRange: DateTimeRange(
        start: _customRange?.start ?? today,
        end: _customRange?.end ?? today,
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _customRange = SpendingRange(picked.start, picked.end);
      _period = period;
    });
  }

  void _openHistory([String? category]) => setState(() {
    _tab = 1;
    _category = category;
  });

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    receiptChannel.setMethodCallHandler(null);
    _timer.cancel();
    _cashFlowRevision.dispose();
    _desktop.dispose();
    _token.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final entries = _entries;
    final compactAction =
        MediaQuery.sizeOf(context).width < 360 ||
        MediaQuery.textScalerOf(context).scale(14) > 19;
    final range = _period == SpendingPeriod.custom
        ? _customRange!
        : SpendingRange.forPeriod(_period, DateTime.now());
    final summary = SpendingSummary(entries ?? const [], range);
    return Scaffold(
      appBar: AppBar(
        title: const TalkerMark(),
        actions: [
          if (_tab == 2 && kDebugMode)
            IconButton(
              tooltip: 'Synthetic bank alerts',
              icon: const Icon(Icons.account_balance_outlined),
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => BankAlertReviewPage(
                    endpoint: desktopEndpoint(_desktop.text, debug: kDebugMode),
                    token: _token.text.trim(),
                  ),
                ),
              ),
            ),
          if (_tab == 1)
            IconButton(
              tooltip: 'Export ledger',
              icon: const Icon(Icons.file_download_outlined),
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => LedgerExportPage(
                    endpoint: desktopEndpoint(_desktop.text, debug: kDebugMode),
                    token: _token.text.trim(),
                    initialRange: range,
                  ),
                ),
              ),
            ),
          if (_tab < 2)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 20),
              child: compactAction
                  ? IconButton.filled(
                      onPressed: _addExpense,
                      icon: const Icon(Icons.add_rounded),
                      tooltip: 'Add expense',
                    )
                  : FilledButton.icon(
                      onPressed: _addExpense,
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Add expense'),
                    ),
            ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: switch (_tab) {
            3 => _buildSync(status),
            2 => ReceiptInboxView(
              key: ValueKey(_receiptRevision),
              analysisEndpoint: desktopEndpoint(
                _desktop.text,
                debug: kDebugMode,
              ),
              backupEndpoint: desktopEndpoint(_desktop.text, debug: false),
              backupToken: _token.text.trim(),
              expenses: _entries ?? const [],
              syncApprovals: _check,
            ),
            _ when entries == null => Center(
              child: _localError
                  ? OutlinedButton(
                      onPressed: _refresh,
                      child: const Text('Retry loading local expenses'),
                    )
                  : const CircularProgressIndicator(),
            ),
            _ => SpendingView(
              key: ValueKey(_tab),
              showHistory: _tab == 1,
              period: _period,
              range: range,
              summary: summary,
              category: _category,
              onSelectPeriod: _selectPeriod,
              onOpenHistory: _openHistory,
              onReviewCategory: (expense) => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => CategoryReviewPage(
                    expense: expense,
                    endpoint: desktopEndpoint(_desktop.text, debug: kDebugMode),
                    token: _token.text.trim(),
                    onAccepted: _check,
                  ),
                ),
              ),
              onOpenCashFlow: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => CashFlowPage(
                    store: _cashFlow,
                    statementRevision: _cashFlowRevision,
                    outbox: widget.outbox,
                    endpoint: desktopEndpoint(_desktop.text, debug: kDebugMode),
                    period: _period,
                    range: range,
                    refreshSync: _check,
                  ),
                ),
              ),
              onOpenSafetyNet: () => Navigator.of(context).push<void>(
                MaterialPageRoute(builder: (_) => const SafetyNetPage()),
              ),
              localError: _localError,
            ),
          },
        ),
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: line)),
        ),
        child: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: (index) => setState(() {
            _tab = index;
            _category = null;
          }),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.pie_chart_outline),
              selectedIcon: Icon(Icons.pie_chart),
              label: 'Spending',
            ),
            NavigationDestination(
              icon: Icon(Icons.receipt_long_outlined),
              selectedIcon: Icon(Icons.receipt_long),
              label: 'Transactions',
            ),
            NavigationDestination(
              icon: Icon(Icons.inbox_outlined),
              selectedIcon: Icon(Icons.inbox),
              label: 'Review',
            ),
            NavigationDestination(icon: Icon(Icons.sync), label: 'Sync'),
          ],
        ),
      ),
    );
  }

  Widget _buildSync(QueueStatus? status) {
    final lastSync = status?.lastSync;
    final lastSyncText = lastSync == null
        ? '—'
        : DateTime.fromMillisecondsSinceEpoch(
            lastSync,
          ).toLocal().toString().substring(0, 16);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
      children: [
        Text('Sync', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 12),
        TalkerPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.computer_rounded, color: jade),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _connection,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text('Queued expenses: ${status?.queued ?? '—'}'),
              Text('Blocked expenses: ${status?.blocked ?? '—'}'),
              Text('Local database: ${status?.bytes ?? '—'} bytes'),
              Text('Last sync: $lastSyncText'),
              if (_localError) const Text('Could not load the local ledger'),
              if (status?.error case final String error) Text(error),
            ],
          ),
        ),
        const SizedBox(height: 20),
        TalkerPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Desktop connection',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _desktop,
                autocorrect: false,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'Desktop URL',
                  prefixIcon: Icon(Icons.link_rounded),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _token,
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'Sync token',
                  prefixIcon: Icon(Icons.key_outlined),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _checking ? null : _saveDesktopAndSync,
                icon: const Icon(Icons.sync_rounded),
                label: Text(_checking ? 'Checking…' : 'Sync now'),
              ),
              OutlinedButton.icon(
                onPressed: _openCategoryTree,
                icon: const Icon(Icons.account_tree_outlined),
                label: const Text('Manage categories'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class AddExpense extends StatefulWidget {
  const AddExpense({super.key, required this.outbox});
  final Outbox outbox;

  @override
  State<AddExpense> createState() => _AddExpenseState();
}

class _AddExpenseState extends State<AddExpense> {
  final _form = GlobalKey<FormState>();
  final _merchant = TextEditingController();
  final _amount = TextEditingController();
  String _category = uncategorized;
  bool _saving = false;

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await widget.outbox.enqueue(
        _merchant.text.trim(),
        parseEgp(_amount.text)!,
        _category,
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save the expense. Try again.')),
      );
    }
  }

  @override
  void dispose() {
    _merchant.dispose();
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: Scaffold(
      appBar: AppBar(title: const Text('Add expense')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: Form(
            key: _form,
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                const TalkerPanel(
                  child: Row(
                    children: [
                      Icon(Icons.payments_outlined, color: jade),
                      SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Cash expenses are saved on this phone first.',
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _merchant,
                  enabled: !_saving,
                  decoration: const InputDecoration(
                    labelText: 'Merchant',
                    prefixIcon: Icon(Icons.storefront_outlined),
                  ),
                  maxLength: 120,
                  textInputAction: TextInputAction.next,
                  validator: (value) {
                    final trimmed = value?.trim() ?? '';
                    return trimmed.isEmpty ||
                            trimmed.runes.length > 120 ||
                            RegExp(r'[\x00-\x1f]').hasMatch(trimmed)
                        ? 'Enter a merchant name'
                        : null;
                  },
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: _amount,
                  enabled: !_saving,
                  decoration: const InputDecoration(
                    labelText: 'Amount (EGP)',
                    prefixIcon: Icon(Icons.payments_outlined),
                  ),
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  validator: (value) => parseEgp(value ?? '') == null
                      ? 'Enter a positive amount with up to two decimal places'
                      : null,
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  initialValue: _category,
                  decoration: const InputDecoration(
                    labelText: 'Category',
                    prefixIcon: Icon(Icons.label_outline_rounded),
                  ),
                  items: [
                    for (final entry in categories.entries)
                      DropdownMenuItem(
                        value: entry.key,
                        child: Text(entry.value),
                      ),
                  ],
                  onChanged: _saving
                      ? null
                      : (value) =>
                            setState(() => _category = value ?? uncategorized),
                ),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  child: Text(_saving ? 'Saving…' : 'Save expense'),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
