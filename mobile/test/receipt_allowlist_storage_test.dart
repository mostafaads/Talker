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

  File savedFile() {
    final key = base64UrlEncode(utf8.encode(appId));
    return File('${folder.path}${Platform.pathSeparator}$key.json');
  }

  test(
    'legacy category becomes a singleton and edits replace one entry',
    () async {
      await savedFile().writeAsString(
        jsonEncode({'appId': appId, 'sourceType': 'payInFull'}),
      );
      final storage = ReceiptAllowlistStorage(folder);
      final entry = (await storage.read(appId))!;
      expect(entry.categories, {ReceiptAppCategory.retail});

      final edited = await AllowlistPickerDraft.edit(entry)
          .select({ReceiptAppCategory.retail, ReceiptAppCategory.installments})
          .commit(storage.save);

      final reopened = ReceiptAllowlistStorage(folder);
      final mixed = (await reopened.read(appId))!;
      expect(mixed.categories, edited!.categories);
      expect(mixed.categories, {
        ReceiptAppCategory.retail,
        ReceiptAppCategory.installments,
      });
      expect(jsonDecode(await savedFile().readAsString()), {
        'appId': appId,
        'categories': ['retail', 'installments'],
      });

      await AllowlistPickerDraft.edit(
        mixed,
      ).select({ReceiptAppCategory.retail}).commit(reopened.save);
      final futureEntry = await ReceiptAllowlistStorage(folder).read(appId);
      final choosePlan = screenManuallySelectedReceipt(
        futureEntry,
        (_) => ScreenEvidence.installmentPlan,
      );
      expect(choosePlan, ReceiptScreeningResult.review);
      expect(mixed.categories, contains(ReceiptAppCategory.installments));
      expect(await folder.list().toList(), hasLength(1));
      expect(await reopened.read('example.synthetic.other'), isNull);
    },
  );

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
      {'appId': appId, 'categories': []},
      {
        'appId': appId,
        'categories': ['retail', 'unknown'],
      },
      {
        'appId': appId,
        'categories': ['unknown'],
        'sourceType': 'payInFull',
      },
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
    ).select({ReceiptAppCategory.retail}).commit(storage.save);

    expect(result, isNull);
    expect(await storage.read(appId), isNull);
  });
}
