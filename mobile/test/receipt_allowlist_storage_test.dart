import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:talker/allowlist_picker_draft.dart';
import 'package:talker/allowlist_source_type.dart';
import 'package:talker/receipt_allowlist_storage.dart';

void main() {
  const appId = 'example.synthetic.payments';
  late Directory folder;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('talker-allowlist-');
  });

  tearDown(() => folder.delete(recursive: true));

  test('reopens an acknowledged selection and an edit from disk', () async {
    final saved = await const AllowlistPickerDraft.add(appId)
        .select(ReceiptSourceType.payInFull)
        .commit(ReceiptAllowlistStorage(folder).save);

    final reopened = ReceiptAllowlistStorage(folder);
    final entry = await reopened.read(appId);
    expect(saved?.sourceType, ReceiptSourceType.payInFull);
    expect(entry?.sourceType, ReceiptSourceType.payInFull);

    final edited = await AllowlistPickerDraft.edit(
      entry!,
    ).select(ReceiptSourceType.both).commit(reopened.save);

    expect(edited?.sourceType, ReceiptSourceType.both);
    expect(
      (await ReceiptAllowlistStorage(folder).read(appId))?.sourceType,
      ReceiptSourceType.both,
    );
    expect(await reopened.read('example.synthetic.other'), isNull);
  });

  test('absent or unrecognized saved types cannot select screening', () async {
    final storage = ReceiptAllowlistStorage(folder);
    expect(await storage.read(appId), isNull);
    expect(
      await const AllowlistPickerDraft.add(appId).commit(storage.save),
      isNull,
    );

    final key = base64UrlEncode(utf8.encode(appId));
    final file = File('${folder.path}${Platform.pathSeparator}$key.json');
    for (final values in [
      {'appId': appId},
      {'appId': appId, 'sourceType': 'future-type'},
      {'appId': 'example.synthetic.other', 'sourceType': 'payInFull'},
    ]) {
      await file.writeAsString(jsonEncode(values));
      final entry = await ReceiptAllowlistStorage(folder).read(appId);
      expect(entry, isNull);
      expect(
        screenAllowlistedReceipt(entry, (_) => fail('Unexpected screening')),
        ReceiptScreeningResult.ignore,
      );
    }
  });

  test('a write failure cannot acknowledge the picker selection', () async {
    final path = '${folder.path}${Platform.pathSeparator}blocked';
    await File(path).writeAsString('synthetic file in place of the directory');
    final storage = ReceiptAllowlistStorage(Directory(path));

    final result = await const AllowlistPickerDraft.add(
      appId,
    ).select(ReceiptSourceType.payInFull).commit(storage.save);

    expect(result, isNull);
    expect(await storage.read(appId), isNull);
  });
}
