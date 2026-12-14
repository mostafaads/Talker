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
import 'cross_currency_evidence.dart';
import 'cross_currency_evidence_page.dart';
import 'ledger.dart';
import 'ledger_export_page.dart';
import 'purchase_anomaly_api.dart';
import 'purchase_anomaly_review_page.dart';
import 'receipt_approval_sync.dart';
import 'receipt_split_page.dart';
import 'receipt_view.dart';
import 'safety_net.dart';
import 'spending_view.dart';
import 'spending_api.dart';
import 'sync.dart';

typedef _SpendingQuery = ({
  Uri desktop,
  String token,
  DateTime start,
  DateTime end,
});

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
  Map<String, CategoryNode> _expenseNodes = const {};
  String? _expenseTreeOrigin;
  DateTime? _expenseTreeChecked;
  bool _expenseTreeHasToken = false;
  SpendingPeriod _period = SpendingPeriod.month;
  SpendingRange? _customRange;
  final _spendingCache = <_SpendingQuery, SpendingTotals>{};
  final _spendingRequests = <_SpendingQuery>{};
  ({_SpendingQuery query, String message})? _spendingNotice;

  SpendingRange get _spendingRange => _period == SpendingPeriod.custom
      ? _customRange!
      : SpendingRange.forPeriod(_period, DateTime.now());

  _SpendingQuery? _spendingQuery(SpendingRange range) {
    final endpoint = desktopEndpoint(_desktop.text, debug: kDebugMode);
    final token = _token.text.trim();
    if (endpoint == null || !RegExp(r'^[!-~]{32,}$').hasMatch(token)) {
      return null;
    }
    return (
      desktop: Uri.parse(endpoint.origin),
      token: token,
      start: range.start,
      end: range.end,
    );
  }

  Future<void> _refreshSpending() async {
    if (!mounted || _tab != 0) return;
    final range = _spendingRange;
    final query = _spendingQuery(range);
    if (query == null || !_spendingRequests.add(query)) return;
    if (!_spendingCache.containsKey(query)) {
      setState(
        () => _spendingNotice = (
          query: query,
          message: 'Loading desktop totals…',
        ),
      );
    }
    SpendingTotals? result;
    int? status;
    try {
      result = await SpendingApi(
        query.desktop,
        query.token,
        debug: kDebugMode,
      ).load(range);
    } on SpendingRequestError catch (error) {
      status = error.status;
    } on Exception {
      // Retain the last validated summary for this exact connection and range.
    } finally {
      _spendingRequests.remove(query);
    }
    if (!mounted || _spendingQuery(_spendingRange) != query) return;
    setState(() {
      if (result != null) {
        _spendingCache.remove(query);
        _spendingCache[query] = result;
        if (_spendingCache.length > 8) {
          _spendingCache.remove(_spendingCache.keys.first);
        }
        _spendingNotice = null;
        return;
      }
      if (status == 401 || status == 404) _spendingCache.remove(query);
      final message = _spendingCache.containsKey(query)
          ? 'Showing the last desktop totals for this period.'
          : 'Showing phone totals. Approved receipt splits may be missing.';
      _spendingNotice = (query: query, message: message);
    });
  }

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

  Future<void> _openCategoryTree() async {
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
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CategoryTreePage(
          api: CategoryTreeApi(endpoint, token, debug: kDebugMode),
          newId: () async =>
              (await AndroidOutbox.channel.invokeMethod<String>('bankId'))!,
        ),
      ),
    );
    if (mounted) unawaited(_refreshExpenseNodes(endpoint, token, force: true));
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
      if (mounted && endpoint != null) {
        unawaited(_refreshExpenseNodes(endpoint, token));
        unawaited(_refreshSpending());
      }
    } catch (_) {
      if (mounted) setState(() => _connection = 'Could not update sync status');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _refreshExpenseNodes(
    Uri endpoint,
    String token, {
    bool force = false,
  }) async {
    if (widget.outbox is! AndroidOutbox) return;
    final now = DateTime.now();
    final hasToken = RegExp(r'^[!-~]{32,}$').hasMatch(token);
    if (!force &&
        _expenseTreeOrigin == endpoint.origin &&
        _expenseTreeHasToken == hasToken &&
        _expenseTreeChecked != null &&
        now.difference(_expenseTreeChecked!) < const Duration(minutes: 2)) {
      return;
    }
    if (_expenseTreeOrigin != endpoint.origin) {
      setState(() {
        _expenseTreeOrigin = endpoint.origin;
        _expenseNodes = const {};
      });
    }
    _expenseTreeChecked = now;
    _expenseTreeHasToken = hasToken;
    final nodes = hasToken
        ? await CategoryTreeApi(
            endpoint,
            token,
            debug: kDebugMode,
          ).loadForExpenses()
        : await CategoryTreeApi.readExpenseCache(endpoint);
    if (mounted &&
        _expenseTreeChecked == now &&
        desktopEndpoint(_desktop.text, debug: kDebugMode)?.origin ==
            endpoint.origin) {
      setState(() => _expenseNodes = nodes);
    }
  }

  Future<void> _addExpense() async {
    final endpoint = desktopEndpoint(_desktop.text, debug: kDebugMode);
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => AddExpense(
          outbox: widget.outbox,
          endpoint: endpoint,
          token: _token.text.trim(),
          nodes: _expenseTreeOrigin == endpoint?.origin
              ? _expenseNodes
              : const {},
        ),
      ),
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
      unawaited(_refreshSpending());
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
    unawaited(_refreshSpending());
  }

  void _openHistory([String? category]) => setState(() {
    _tab = 1;
    _category = category;
  });

  void _openCrossCurrency(LedgerEntry entry) {
    final endpoint = desktopEndpoint(_desktop.text, debug: kDebugMode);
    final token = _token.text.trim();
    final transaction = entry.transactionId;
    if (endpoint == null || transaction == null) return;
    final api = CrossCurrencyEvidenceApi(endpoint, token, debug: kDebugMode);
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CrossCurrencyEvidencePage(
          merchant: entry.merchant,
          charge: displayAmount(entry.currency, entry.amountMinor),
          transaction: transaction,
          origin: endpoint.origin,
          load: () => api.detail(transaction),
          approve: api.approve,
        ),
      ),
    );
  }

  void _openReceiptSplit(LedgerEntry entry) {
    final endpoint = desktopEndpoint(_desktop.text, debug: kDebugMode);
    if (endpoint == null || entry.transactionId == null) return;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ReceiptSplitPage(
          expense: entry,
          endpoint: endpoint,
          token: _token.text.trim(),
        ),
      ),
    );
  }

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
    final range = _spendingRange;
    final spendingQuery = _spendingQuery(range);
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
              onSpendingHints:
                  spendingQuery != null && widget.outbox is AndroidOutbox
                  ? () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => PurchaseAnomalyReviewPage(
                          api: PurchaseAnomalyApi(
                            spendingQuery.desktop,
                            spendingQuery.token,
                            debug: kDebugMode,
                          ),
                          loadLedger: () => (widget.outbox as AndroidOutbox)
                              .ledgerForDesktop(spendingQuery.desktop.origin),
                        ),
                      ),
                    )
                  : null,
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
              desktopTotals: _spendingCache[spendingQuery],
              totalsNotice:
                  spendingQuery != null &&
                      _spendingNotice?.query == spendingQuery
                  ? _spendingNotice?.message
                  : null,
              category: _category,
              expenseNodes:
                  _expenseTreeOrigin ==
                      desktopEndpoint(_desktop.text, debug: kDebugMode)?.origin
                  ? _expenseNodes
                  : const {},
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
              onReviewCrossCurrency: spendingQuery == null
                  ? null
                  : _openCrossCurrency,
              onReviewReceiptSplit: spendingQuery == null
                  ? null
                  : _openReceiptSplit,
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
          onDestinationSelected: (index) {
            setState(() {
              _tab = index;
              _category = null;
            });
            if (index == 0) unawaited(_refreshSpending());
          },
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
  const AddExpense({
    super.key,
    required this.outbox,
    this.endpoint,
    this.token = '',
    this.nodes = const {},
  });
  final Outbox outbox;
  final Uri? endpoint;
  final String token;
  final Map<String, CategoryNode> nodes;

  @override
  State<AddExpense> createState() => _AddExpenseState();
}

class _AddExpenseState extends State<AddExpense> {
  final _form = GlobalKey<FormState>();
  final _merchant = TextEditingController();
  final _amount = TextEditingController();
  LedgerCategory? _category = (fallback: uncategorized, node: null);
  late Map<String, CategoryNode> _nodes = widget.nodes;
  String? _categoryNotice;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    if (widget.outbox is AndroidOutbox && widget.endpoint != null) {
      unawaited(_loadCategories());
    }
  }

  Future<void> _loadCategories() async {
    final endpoint = widget.endpoint!;
    final cached = await CategoryTreeApi.readExpenseCache(endpoint);
    if (!mounted) return;
    if (cached.isNotEmpty) _setNodes(cached);
    if (!RegExp(r'^[!-~]{32,}$').hasMatch(widget.token)) return;
    final nodes = await CategoryTreeApi(
      endpoint,
      widget.token,
      debug: kDebugMode,
    ).loadForExpenses();
    if (!mounted) return;
    _setNodes(nodes);
  }

  void _setNodes(Map<String, CategoryNode> nodes) {
    setState(() {
      _nodes = nodes;
      if (_category?.node != null &&
          !expenseCategoryChoices(nodes).contains(_category)) {
        _category = null;
        _categoryNotice =
            'That custom category is unavailable. Choose a category again.';
      }
    });
  }

  Future<void> _save() async {
    final category = _category;
    if (_saving || category == null || !_form.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final merchant = _merchant.text.trim();
      final amount = parseEgp(_amount.text)!;
      final outbox = widget.outbox;
      if (category.node != null) {
        if (outbox is! AndroidOutbox || widget.endpoint == null) {
          throw StateError('A custom category needs its paired desktop');
        }
        await outbox.enqueueCustom(
          widget.endpoint!.origin,
          merchant,
          amount,
          category,
        );
      } else {
        await outbox.enqueue(merchant, amount, category.fallback);
      }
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
                DropdownButtonFormField<LedgerCategory>(
                  key: ValueKey(_nodes),
                  initialValue: _category,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Category',
                    prefixIcon: Icon(Icons.label_outline_rounded),
                  ),
                  items: [
                    for (final entry in expenseCategoryChoices(_nodes))
                      DropdownMenuItem(
                        value: entry,
                        child: Text(
                          expenseCategoryLabel(entry, _nodes),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: _saving
                      ? null
                      : (value) => setState(() {
                          _category = value;
                          _categoryNotice = null;
                        }),
                ),
                if (_categoryNotice case final notice?) Text(notice),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: _saving || _category == null ? null : _save,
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
