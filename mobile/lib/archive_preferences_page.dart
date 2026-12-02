import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'archive_retention.dart';

class ArchivePreferencesPage extends StatefulWidget {
  const ArchivePreferencesPage({super.key, required this.channel});

  final MethodChannel channel;

  @override
  State<ArchivePreferencesPage> createState() => _ArchivePreferencesPageState();
}

class _ArchivePreferencesPageState extends State<ArchivePreferencesPage> {
  late Future<ArchiveTransferPreferences?> _preferences = _load();
  bool _saving = false;

  Future<ArchiveTransferPreferences?> _load() async {
    final values = await widget.channel.invokeMapMethod<String, Object?>(
      'archivePreferences',
    );
    if (values == null) return null;
    final start = values['startMinute'] as int;
    final end = values['endMinute'] as int;
    return ArchiveTransferPreferences(
      allowMobileData: values['mobileData'] == true,
      startMinute: start < 0 ? 0 : start,
      endMinute: end < 0 ? 0 : end,
    );
  }

  Future<void> _save(String method, Map<String, Object> values) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      if (await widget.channel.invokeMethod<bool>(method, values) != true) {
        throw PlatformException(code: 'ARCHIVE_PREFS');
      }
      if (mounted) {
        final updated = _load();
        setState(() {
          _preferences = updated;
        });
      }
    } on PlatformException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not save the archive preference'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  TimeOfDay _time(int minute) =>
      TimeOfDay(hour: minute ~/ 60, minute: minute % 60);

  int _minute(TimeOfDay time) => time.hour * 60 + time.minute;

  Future<void> _editWindow(ArchiveTransferPreferences policy) async {
    final start = await showTimePicker(
      context: context,
      initialTime: _time(policy.startMinute),
      helpText: 'Earliest transfer time',
    );
    if (start == null || !mounted) return;
    final end = await showTimePicker(
      context: context,
      initialTime: _time(policy.endMinute),
      helpText: 'Latest transfer time',
    );
    if (end == null || !mounted) return;
    if (start == end) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Choose two different times for the transfer window'),
        ),
      );
      return;
    }
    await _save('saveArchiveWindow', {
      'startMinute': _minute(start),
      'endMinute': _minute(end),
    });
  }

  @override
  Widget build(BuildContext context) {
    final cutoff = MaterialLocalizations.of(
      context,
    ).formatMediumDate(archiveCutoff(DateTime.now()));
    return Scaffold(
      appBar: AppBar(title: const Text('Archive settings')),
      body: FutureBuilder(
        future: _preferences,
        builder: (context, snapshot) {
          if (snapshot.hasError ||
              (snapshot.connectionState == ConnectionState.done &&
                  !snapshot.hasData)) {
            return Center(
              child: OutlinedButton(
                onPressed: () {
                  final retry = _load();
                  setState(() {
                    _preferences = retry;
                  });
                },
                child: const Text('Reload archive settings'),
              ),
            );
          }
          final policy = snapshot.data;
          if (policy == null) {
            return const Center(child: CircularProgressIndicator());
          }
          final window = policy.startMinute == policy.endMinute
              ? 'Choose a window in Cairo time'
              : '${_time(policy.startMinute).format(context)} to ${_time(policy.endMinute).format(context)} · Cairo time';
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Keep the last three months'),
                subtitle: Text(
                  'Keep items dated $cutoff or later on this phone.',
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Allow mobile data for backups'),
                subtitle: Text(
                  policy.allowMobileData
                      ? 'Wi-Fi or mobile data'
                      : 'Wi-Fi only',
                ),
                value: policy.allowMobileData,
                onChanged: _saving
                    ? null
                    : (allow) => _save('backupAllowData', {'allow': allow}),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Preferred transfer window'),
                subtitle: Text(window),
                trailing: const Icon(Icons.schedule_outlined),
                onTap: _saving ? null : () => _editWindow(policy),
              ),
            ],
          );
        },
      ),
    );
  }
}
