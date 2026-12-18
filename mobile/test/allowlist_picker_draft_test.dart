import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:talker/allowlist_picker_draft.dart';
import 'package:talker/allowlist_source_type.dart';

void main() {
  test(
    'adding and editing only expose a typed app after a committed save',
    () async {
      const draft = AllowlistPickerDraft.add('example.synthetic.picker');
      final paths = <ReceiptScreeningPath>[];
      ReceiptAllowlistEntry? saved;
      var saveCalls = 0;

      Future<void> submit(
        AllowlistPickerDraft draft,
        Future<bool> Function() write,
      ) async {
        final entry = await draft.commit((values) async {
          saveCalls++;
          if (!await write()) return false;
          saved = ReceiptAllowlistEntry.fromSaved(values);
          return true;
        });
        if (entry == null) return;
        expect(entry.toSaved(), saved!.toSaved());
        screenAllowlistedReceipt(entry, (path) {
          paths.add(path);
          return ScreenEvidence.inconclusive;
        });
      }

      await submit(draft, () async => true);
      expect(saveCalls, 0);
      expect(paths, isEmpty);

      final pending = Completer<bool>();
      final adding = submit(
        draft.select({ReceiptAppCategory.retail}),
        () => pending.future,
      );
      expect(saveCalls, 1);
      expect(saved, isNull);
      expect(paths, isEmpty);
      pending.complete(true);
      await adding;
      expect(paths, [ReceiptScreeningPath.purchase]);

      final edit = AllowlistPickerDraft.edit(saved!);
      expect(edit.categories, {ReceiptAppCategory.retail});
      final proposed = edit.select({
        ReceiptAppCategory.retail,
        ReceiptAppCategory.installments,
      });
      await submit(proposed, () async => false);
      await submit(
        proposed,
        () async => throw const FormatException('Synthetic save failure'),
      );
      expect(paths, [ReceiptScreeningPath.purchase]);
      expect(saved?.categories, {ReceiptAppCategory.retail});

      await submit(proposed, () async => true);
      expect(saved?.appId, draft.appId);
      expect(saved?.categories, {
        ReceiptAppCategory.retail,
        ReceiptAppCategory.installments,
      });
      expect(paths, [
        ReceiptScreeningPath.purchase,
        ReceiptScreeningPath.distinguishReceipt,
      ]);
    },
  );
}
