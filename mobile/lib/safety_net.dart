import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'ledger.dart';
import 'sync.dart';

const _assetTypes = {
  'savings': 'Savings',
  'investment': 'Investment',
  'property': 'Property',
  'other': 'Other',
};
const _availability = {
  'readily_available': 'Readily available',
  'less_liquid': 'Less liquid',
  null: 'Availability unspecified',
};

typedef Asset = ({String id, String label, String type, String? availability});
typedef Valuation = ({
  String assetId,
  DateTime date,
  int amount,
  String currency,
});
typedef SafetyNetOverview = ({
  List<Asset> assets,
  Map<String, Valuation> latest,
});

class AndroidSafetyNet {
  const AndroidSafetyNet();

  Future<SafetyNetOverview> overview() async {
    final data = (await AndroidOutbox.channel
        .invokeMapMethod<String, List<Object?>>('safetyNet'))!;
    final assets = [
      for (final row in data['assets']!.cast<Map<Object?, Object?>>())
        (
          id: row['asset_id'] as String,
          label: row['label'] as String,
          type: row['asset_type'] as String,
          availability: row['availability'] as String?,
        ),
    ];
    final latest = <String, Valuation>{};
    for (final row in data['valuations']!.cast<Map<Object?, Object?>>()) {
      final value = _readValuation(row);
      latest[value.assetId] = value;
    }
    return (assets: assets, latest: latest);
  }

  Future<List<Valuation>> history(String assetId) async {
    final rows = (await AndroidOutbox.channel
        .invokeListMethod<Map<Object?, Object?>>('assetValuations', {
          'assetId': assetId,
        }))!;
    return rows.map(_readValuation).toList();
  }

  Valuation _readValuation(Map<Object?, Object?> row) => (
    assetId: row['asset_id'] as String,
    date: DateTime.parse('${row['valuation_date']}T00:00:00Z'),
    amount: row['amount_minor'] as int,
    currency: row['currency'] as String,
  );

  Future<void> addAsset(String label, String type, String? availability) =>
      AndroidOutbox.channel.invokeMethod<void>('addAsset', {
        'label': label,
        'assetType': type,
        'availability': availability,
      });

  Future<void> addValuation(
    String assetId,
    DateTime date,
    int amount,
    String currency,
  ) => AndroidOutbox.channel.invokeMethod<void>('addAssetValuation', {
    'assetId': assetId,
    'date': date.toIso8601String().split('T').first,
    'amount': amount,
    'currency': currency,
  });
}

class SafetyNetPage extends StatefulWidget {
  const SafetyNetPage({super.key});

  @override
  State<SafetyNetPage> createState() => _SafetyNetPageState();
}

class _SafetyNetPageState extends State<SafetyNetPage> {
  final _store = const AndroidSafetyNet();
  late Future<SafetyNetOverview> _overview = _store.overview();

  void _reload() {
    final next = _store.overview();
    setState(() {
      _overview = next;
    });
  }

  Future<void> _addAsset() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => _SafetyNetEditor(store: _store)),
    );
    if (mounted) _reload();
  }

  Future<void> _openAsset(Asset asset) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => _AssetDetails(asset: asset, store: _store),
      ),
    );
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Safety net')),
      body: FutureBuilder(
        future: _overview,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: OutlinedButton(
                onPressed: _reload,
                child: const Text('Retry loading assets'),
              ),
            );
          }
          final overview = snapshot.data;
          if (overview == null) {
            return const Center(child: CircularProgressIndicator());
          }
          final text = Theme.of(context).textTheme;
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
            children: [
              TalkerPanel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Asset values', style: text.titleLarge),
                    const SizedBox(height: 4),
                    const Text('Saved on this phone'),
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      onPressed: _addAsset,
                      icon: const Icon(Icons.add),
                      label: const Text('Add asset'),
                    ),
                  ],
                ),
              ),
              if (overview.assets.isEmpty) ...[
                const SizedBox(height: 16),
                const Text('Add a reserve, investment or other asset.'),
              ],
              for (final group in _availability.entries)
                _AssetGroup(
                  heading: group.value,
                  assets: overview.assets.where(
                    (asset) => asset.availability == group.key,
                  ),
                  latest: overview.latest,
                  onOpen: _openAsset,
                ),
            ],
          );
        },
      ),
    );
  }
}

class _AssetGroup extends StatelessWidget {
  const _AssetGroup({
    required this.heading,
    required this.assets,
    required this.latest,
    required this.onOpen,
  });

  final String heading;
  final Iterable<Asset> assets;
  final Map<String, Valuation> latest;
  final ValueChanged<Asset> onOpen;

  @override
  Widget build(BuildContext context) {
    final group = assets.toList();
    if (group.isEmpty) return const SizedBox.shrink();
    final totals = <String, int>{};
    for (final asset in group) {
      final value = latest[asset.id];
      if (value != null) {
        totals.update(
          value.currency,
          (sum) => sum + value.amount,
          ifAbsent: () => value.amount,
        );
      }
    }
    final currencies = totals.keys.toList()..sort();
    final text = Theme.of(context).textTheme;
    final dates = MaterialLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(heading, style: text.titleLarge),
          if (currencies.isNotEmpty)
            Text(
              currencies
                  .map((code) => displayAmount(code, totals[code]!))
                  .join(' · '),
              style: text.titleMedium,
            ),
          const SizedBox(height: 8),
          for (final asset in group)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: TalkerPanel(
                padding: EdgeInsets.zero,
                child: ListTile(
                  title: Text(asset.label),
                  subtitle: Text(switch (latest[asset.id]) {
                    final Valuation value =>
                      '${displayAmount(value.currency, value.amount)} · ${dates.formatShortDate(value.date)}',
                    null => 'No valuation yet',
                  }),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => onOpen(asset),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _AssetDetails extends StatefulWidget {
  const _AssetDetails({required this.asset, required this.store});
  final Asset asset;
  final AndroidSafetyNet store;

  @override
  State<_AssetDetails> createState() => _AssetDetailsState();
}

class _AssetDetailsState extends State<_AssetDetails> {
  late Future<List<Valuation>> _history = widget.store.history(widget.asset.id);

  void _reload() {
    final next = widget.store.history(widget.asset.id);
    setState(() {
      _history = next;
    });
  }

  Future<void> _addValuation() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) =>
            _SafetyNetEditor(store: widget.store, asset: widget.asset),
      ),
    );
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final asset = widget.asset;
    final dates = MaterialLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(asset.label)),
      body: FutureBuilder(
        future: _history,
        builder: (context, snapshot) => ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            Text(
              '${_assetTypes[asset.type] ?? asset.type} · ${_availability[asset.availability]}',
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _addValuation,
              icon: const Icon(Icons.add),
              label: const Text('Add valuation'),
            ),
            const SizedBox(height: 18),
            Text(
              'Valuation history',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (snapshot.hasError)
              OutlinedButton(
                onPressed: _reload,
                child: const Text('Retry loading valuations'),
              )
            else if (snapshot.data case final values?)
              if (values.isEmpty)
                const Text('No valuation yet')
              else
                for (final value in values)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(displayAmount(value.currency, value.amount)),
                    subtitle: Text(dates.formatFullDate(value.date)),
                  )
            else
              const Center(child: CircularProgressIndicator()),
          ],
        ),
      ),
    );
  }
}

class _SafetyNetEditor extends StatefulWidget {
  const _SafetyNetEditor({required this.store, this.asset});
  final AndroidSafetyNet store;
  final Asset? asset;

  @override
  State<_SafetyNetEditor> createState() => _SafetyNetEditorState();
}

class _SafetyNetEditorState extends State<_SafetyNetEditor> {
  final _input = TextEditingController();
  var _assetType = 'savings';
  var _access = 'readily_available';
  var _currency = 'EGP';
  var _date = cairoDay(DateTime.now());
  bool _saving = false;
  String? _error;

  Future<void> _save() async {
    if (_saving) return;
    final asset = widget.asset;
    final value = _input.text.trim();
    final amount = asset == null
        ? null
        : parseDecimalAmount(value, maxWholeDigits: 12, allowZero: true);
    if (value.isEmpty || (asset != null && amount == null)) {
      setState(
        () => _error = asset == null
            ? 'Enter an asset name'
            : 'Enter a value with up to two decimal places',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (asset == null) {
        await widget.store.addAsset(
          value,
          _assetType,
          _access == 'unknown' ? null : _access,
        );
      } else {
        await widget.store.addValuation(asset.id, _date, amount!, _currency);
      }
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Could not save. Try again.';
          _saving = false;
        });
      }
    }
  }

  Future<void> _pickDate() async {
    final today = cairoDay(DateTime.now());
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      currentDate: today,
      firstDate: DateTime(1900),
      lastDate: today,
    );
    if (picked != null && mounted) {
      setState(
        () => _date = DateTime.utc(picked.year, picked.month, picked.day),
      );
    }
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final addingAsset = widget.asset == null;
    final dates = MaterialLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(addingAsset ? 'Add asset' : 'Add valuation')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          TextField(
            controller: _input,
            enabled: !_saving,
            keyboardType: addingAsset
                ? TextInputType.text
                : const TextInputType.numberWithOptions(decimal: true),
            maxLength: addingAsset ? 120 : null,
            decoration: InputDecoration(
              labelText: addingAsset ? 'Asset name' : 'Value',
              errorText: _error,
            ),
          ),
          const SizedBox(height: 12),
          if (addingAsset) ...[
            DropdownButtonFormField<String>(
              initialValue: _assetType,
              decoration: const InputDecoration(labelText: 'Asset type'),
              items: [
                for (final type in _assetTypes.entries)
                  DropdownMenuItem(value: type.key, child: Text(type.value)),
              ],
              onChanged: _saving
                  ? null
                  : (type) => setState(() => _assetType = type!),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _access,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Availability'),
              items: [
                for (final option in _availability.entries)
                  DropdownMenuItem(
                    value: option.key ?? 'unknown',
                    child: Text(option.value),
                  ),
              ],
              onChanged: _saving
                  ? null
                  : (value) => setState(() => _access = value!),
            ),
          ] else ...[
            DropdownButtonFormField<String>(
              initialValue: _currency,
              decoration: const InputDecoration(labelText: 'Currency'),
              items: [
                for (final code in ['EGP', 'USD'])
                  DropdownMenuItem(value: code, child: Text(code)),
              ],
              onChanged: _saving
                  ? null
                  : (code) => setState(() => _currency = code!),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _saving ? null : _pickDate,
              icon: const Icon(Icons.calendar_today_outlined),
              label: Text('Valuation date · ${dates.formatShortDate(_date)}'),
            ),
          ],
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(addingAsset ? 'Save asset' : 'Save valuation'),
          ),
        ],
      ),
    );
  }
}
