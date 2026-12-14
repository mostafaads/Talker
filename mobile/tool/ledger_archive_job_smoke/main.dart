import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:talker/ledger_archive_storage.dart';
import 'package:talker/ledger_archive_worker.dart';

const _channel = MethodChannel('talker/test/ledger-archive-job');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final values = (await _channel.invokeMapMethod<String, String>('fixture'))!;
  const origin = 'http://127.0.0.1:18774';
  final result = await runLedgerArchiveWorker(
    storage: const LedgerArchiveStorage(channel: _channel),
    endpoint: Uri.parse(origin),
    token: values['token'],
    now: () => DateTime.parse(values['now']!),
    syntheticLoopback: true,
  );
  await _channel.invokeMethod<void>('finish', result.name);
}
