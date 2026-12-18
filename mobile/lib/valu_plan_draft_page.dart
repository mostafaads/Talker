import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'valu_plan_draft.dart';

class ValuPlanDraftPage extends StatelessWidget {
  const ValuPlanDraftPage({
    super.key,
    required this.channel,
    required this.evidenceId,
    required this.extractedText,
  });

  final MethodChannel channel;
  final String evidenceId;
  final String extractedText;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Installment schedule draft')),
    body: _DraftLoader(
      channel: channel,
      evidenceId: evidenceId,
      extractedText: extractedText,
    ),
  );
}

class _DraftLoader extends StatefulWidget {
  const _DraftLoader({
    required this.channel,
    required this.evidenceId,
    required this.extractedText,
  });

  final MethodChannel channel;
  final String evidenceId;
  final String extractedText;

  @override
  State<_DraftLoader> createState() => _DraftLoaderState();
}

class _DraftLoaderState extends State<_DraftLoader> {
  late Future<ValuPlanDraft> _draft = _load();

  Future<ValuPlanDraft> _load() async {
    final payload = await widget.channel.invokeMethod<String>(
      'readValuPlanDraft',
      {'id': widget.evidenceId},
    );
    return payload == null
        ? ValuPlanDraft.fromText(widget.extractedText)
        : ValuPlanDraft.decode(payload);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<ValuPlanDraft>(
    future: _draft,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      if (snapshot.hasError) {
        return Center(
          child: OutlinedButton(
            onPressed: () => setState(() => _draft = _load()),
            child: const Text('Retry loading schedule draft'),
          ),
        );
      }
      return _DraftEditor(
        draft: snapshot.requireData,
        extractedText: widget.extractedText,
        save: (draft) => widget.channel.invokeMethod<void>(
          'saveValuPlanDraft',
          {'id': widget.evidenceId, 'draft': draft.encode()},
        ),
      );
    },
  );
}

class _DraftEditor extends StatefulWidget {
  const _DraftEditor({
    required this.draft,
    required this.extractedText,
    required this.save,
  });

  final ValuPlanDraft draft;
  final String extractedText;
  final Future<void> Function(ValuPlanDraft) save;

  @override
  State<_DraftEditor> createState() => _DraftEditorState();
}

class _DraftEditorState extends State<_DraftEditor> {
  late String _label = widget.draft.label;
  late final _rows = widget.draft.rows.toList();
  late final _keys = [for (final _ in _rows) UniqueKey()];
  bool _saving = false;

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await widget.save(ValuPlanDraft(_label.trim(), _rows));
      if (mounted) Navigator.of(context).pop();
    } on PlatformException {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save the private draft.')),
      );
    }
  }

  Widget _field(
    String label,
    String value,
    ValueChanged<String> change, {
    String? helper,
    int maxLength = 80,
  }) => TextFormField(
    initialValue: value,
    enabled: !_saving,
    maxLength: maxLength,
    decoration: InputDecoration(
      labelText: label,
      helperText: helper,
      counterText: '',
    ),
    onChanged: (text) => setState(() => change(text.trim())),
  );

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Expanded(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text('Private draft. Saving records no payments.'),
            _field(
              'Plan label',
              _label,
              (text) => _label = text,
              helper: _label.isEmpty ? 'Missing label' : null,
            ),
            if (widget.extractedText.isNotEmpty)
              ExpansionTile(
                title: const Text('Text from this image'),
                children: [SelectableText(widget.extractedText)],
              ),
            for (final (index, row) in _rows.indexed)
              Column(
                key: _keys[index],
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      row.number.isEmpty
                          ? 'Schedule row ${index + 1}'
                          : 'Installment ${row.number}',
                    ),
                    subtitle: row.conflict
                        ? const Text('Conflicting reads. Check the screenshot.')
                        : null,
                    trailing: IconButton(
                      tooltip: 'Remove row',
                      onPressed: _saving
                          ? null
                          : () => setState(() {
                              _rows.removeAt(index);
                              _keys.removeAt(index);
                            }),
                      icon: const Icon(Icons.remove_circle_outline),
                    ),
                  ),
                  _field(
                    'Due date',
                    row.date,
                    (text) => _rows[index] = (
                      number: row.number,
                      date: text,
                      amount: row.amount,
                      currency: row.currency,
                      conflict: row.conflict,
                    ),
                    helper: row.date.isEmpty
                        ? 'Missing date · YYYY-MM-DD'
                        : isValuDueDate(row.date)
                        ? null
                        : 'Unclear date · YYYY-MM-DD',
                  ),
                  _field(
                    'Amount',
                    row.amount,
                    (text) => _rows[index] = (
                      number: row.number,
                      date: row.date,
                      amount: text,
                      currency: row.currency,
                      conflict: row.conflict,
                    ),
                    helper: row.amount.isEmpty
                        ? 'Optional · missing'
                        : isValuDraftAmount(row.amount)
                        ? null
                        : 'Unclear amount',
                  ),
                  _field(
                    'Currency',
                    row.currency,
                    (text) => _rows[index] = (
                      number: row.number,
                      date: row.date,
                      amount: row.amount,
                      currency: text.toUpperCase(),
                      conflict: row.conflict,
                    ),
                    helper: row.currency.isEmpty
                        ? 'Optional · missing'
                        : const {'EGP', 'USD', 'EUR'}.contains(row.currency)
                        ? null
                        : 'Check currency code',
                  ),
                ],
              ),
            TextButton.icon(
              onPressed: _saving || _rows.length >= 60
                  ? null
                  : () => setState(() {
                      _keys.add(UniqueKey());
                      _rows.add((
                        number: '',
                        date: '',
                        amount: '',
                        currency: '',
                        conflict: false,
                      ));
                    }),
              icon: const Icon(Icons.add),
              label: const Text('Add due date'),
            ),
          ],
        ),
      ),
      SafeArea(
        minimum: const EdgeInsets.all(16),
        child: FilledButton(
          onPressed: _saving ? null : _save,
          child: const Text('Save private draft'),
        ),
      ),
    ],
  );
}
