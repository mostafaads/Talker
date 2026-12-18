import 'package:flutter_test/flutter_test.dart';
import 'package:talker/allowlist_source_type.dart';
import 'package:talker/valu_plan_draft.dart';

void main() {
  test('legacy entries migrate without a mixed category', () {
    for (final (type, categories) in [
      ('payInFull', {ReceiptAppCategory.retail}),
      ('installmentProvider', {ReceiptAppCategory.installments}),
      ('bankWallet', {ReceiptAppCategory.bankWallet}),
      ('both', {ReceiptAppCategory.retail, ReceiptAppCategory.installments}),
    ]) {
      final entry = ReceiptAllowlistEntry.fromSaved({
        'appId': 'example.synthetic.legacy',
        'sourceType': type,
      });
      expect(entry?.categories, categories);
    }
    final entry = ReceiptAllowlistEntry.fromSaved({
      'appId': 'example.synthetic.three',
      'categories': ['bankWallet', 'retail', 'retail', 'installments'],
    });
    expect(entry?.toSaved()['categories'], [
      'retail',
      'installments',
      'bankWallet',
    ]);
  });

  test(
    'manually selected images use evidence within the saved category set',
    () {
      final mixed = ReceiptAllowlistEntry.fromSaved({
        'appId': 'example.synthetic.market',
        'categories': ['retail', 'installments'],
      });
      for (final (evidence, route) in [
        (
          ScreenEvidence.purchaseReceipt,
          ReceiptScreeningResult.purchaseEvidence,
        ),
        (ScreenEvidence.installmentPlan, ReceiptScreeningResult.scheduleDraft),
        (
          ScreenEvidence.installmentPayment,
          ReceiptScreeningResult.installmentEvidence,
        ),
        (ScreenEvidence.inconclusive, ReceiptScreeningResult.review),
        (ScreenEvidence.transferConfirmation, ReceiptScreeningResult.review),
        (ScreenEvidence.sensitive, ReceiptScreeningResult.ignore),
      ]) {
        final paths = <ReceiptScreeningPath>[];
        final result = screenManuallySelectedReceipt(mixed, (path) {
          paths.add(path);
          return evidence;
        });
        expect(result, route);
        expect(paths, [ReceiptScreeningPath.distinguishReceipt]);
      }

      expect(
        screenManuallySelectedReceipt(null, (_) => fail('No known app')),
        ReceiptScreeningResult.review,
      );
      expect(
        screenAllowlistedReceipt(null, (_) => fail('No known app')),
        ReceiptScreeningResult.ignore,
      );
    },
  );

  test('the same private schedule editor model accepts another provider', () {
    for (final (appId, categories, expectedPath, label) in [
      (
        'example.synthetic.market',
        ['retail', 'installments'],
        ReceiptScreeningPath.distinguishReceipt,
        'Retail checkout plan',
      ),
      (
        'example.synthetic.provider',
        ['installments'],
        ReceiptScreeningPath.installments,
        'Independent provider plan',
      ),
    ]) {
      final entry = ReceiptAllowlistEntry.fromSaved({
        'appId': appId,
        'categories': categories,
      });
      final route = screenManuallySelectedReceipt(entry, (path) {
        expect(path, expectedPath);
        return ScreenEvidence.installmentPlan;
      });
      expect(route, ReceiptScreeningResult.scheduleDraft);
      final draft = ValuPlanDraft.fromText('''
Plan: $label
Plan ID: TEST-123
Installment 1 Due 2027-01-20 EGP 120.00
''');
      expect(draft.label, label);
      expect(draft.rows.single.date, '2027-01-20');
      expect(draft.rows.single.currency, 'EGP');
    }
  });

  test('single categories retain their focused screening paths', () {
    for (final (category, expectedPath, evidence, result) in [
      (
        'retail',
        ReceiptScreeningPath.purchase,
        ScreenEvidence.purchaseReceipt,
        ReceiptScreeningResult.purchaseEvidence,
      ),
      (
        'retail',
        ReceiptScreeningPath.purchase,
        ScreenEvidence.installmentPlan,
        ReceiptScreeningResult.review,
      ),
      (
        'retail',
        ReceiptScreeningPath.purchase,
        ScreenEvidence.unrelated,
        ReceiptScreeningResult.ignore,
      ),
      (
        'bankWallet',
        ReceiptScreeningPath.paymentEvidence,
        ScreenEvidence.transferConfirmation,
        ReceiptScreeningResult.reconciliationEvidence,
      ),
    ]) {
      final entry = ReceiptAllowlistEntry.fromSaved({
        'appId': 'example.synthetic.focused',
        'categories': [category],
      });
      expect(
        screenAllowlistedReceipt(entry, (path) {
          expect(path, expectedPath);
          return evidence;
        }),
        result,
      );
    }
  });
}
