import 'package:flutter_test/flutter_test.dart';
import 'package:talker/allowlist_source_type.dart';

void main() {
  test(
    'only a saved source type selects a screening path for synthetic evidence',
    () {
      const appId = 'example.synthetic.receipts';
      final missing = ReceiptAllowlistEntry.fromSaved({'appId': appId});
      expect(
        screenAllowlistedReceipt(
          missing,
          (_) => throw StateError('Unexpected screening'),
        ),
        ReceiptScreeningResult.ignore,
      );
      expect(
        ReceiptAllowlistEntry.fromSaved({
          'appId': appId,
          'sourceType': 'unknown',
        }),
        isNull,
      );

      const original = ReceiptAllowlistEntry(
        appId: appId,
        sourceType: ReceiptSourceType.payInFull,
      );
      for (final (type, path, evidence, expected) in [
        (
          ReceiptSourceType.payInFull,
          ReceiptScreeningPath.purchase,
          ScreenEvidence.purchaseReceipt,
          ReceiptScreeningResult.purchaseEvidence,
        ),
        (
          ReceiptSourceType.installmentProvider,
          ReceiptScreeningPath.installments,
          ScreenEvidence.installmentPlan,
          ReceiptScreeningResult.installmentEvidence,
        ),
        (
          ReceiptSourceType.both,
          ReceiptScreeningPath.distinguishReceipt,
          ScreenEvidence.purchaseReceipt,
          ReceiptScreeningResult.purchaseEvidence,
        ),
        (
          ReceiptSourceType.both,
          ReceiptScreeningPath.distinguishReceipt,
          ScreenEvidence.inconclusive,
          ReceiptScreeningResult.review,
        ),
        (
          ReceiptSourceType.bankWallet,
          ReceiptScreeningPath.paymentEvidence,
          ScreenEvidence.transferConfirmation,
          ReceiptScreeningResult.reconciliationEvidence,
        ),
        (
          ReceiptSourceType.bankWallet,
          ReceiptScreeningPath.paymentEvidence,
          ScreenEvidence.sensitive,
          ReceiptScreeningResult.ignore,
        ),
        (
          ReceiptSourceType.payInFull,
          ReceiptScreeningPath.purchase,
          ScreenEvidence.installmentPlan,
          ReceiptScreeningResult.review,
        ),
        (
          ReceiptSourceType.payInFull,
          ReceiptScreeningPath.purchase,
          ScreenEvidence.unrelated,
          ReceiptScreeningResult.ignore,
        ),
      ]) {
        final entry = ReceiptAllowlistEntry.fromSaved(
          original.withSourceType(type).toSaved(),
        )!;
        expect(entry.appId, appId);
        final called = <ReceiptScreeningPath>[];
        expect(
          screenAllowlistedReceipt(entry, (selected) {
            called.add(selected);
            return evidence;
          }),
          expected,
        );
        expect(called, [path]);
      }
      expect(original.sourceType, ReceiptSourceType.payInFull);
    },
  );
}
