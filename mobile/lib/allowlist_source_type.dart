enum ReceiptAppCategory { retail, installments, bankWallet }

/// The categories are explicit routing hints for one saved app.
class ReceiptAllowlistEntry {
  ReceiptAllowlistEntry._(this.appId, Set<ReceiptAppCategory> categories)
    : categories = Set.unmodifiable(categories);

  final String appId;
  final Set<ReceiptAppCategory> categories;

  static ReceiptAllowlistEntry? fromSaved(Map<String, Object?> values) {
    final appId = values['appId'];
    if (appId is! String || appId.trim().isEmpty) return null;

    final rawCategories = values.containsKey('categories')
        ? values['categories']
        : switch (values['sourceType']) {
            'payInFull' => ['retail'],
            'installmentProvider' => ['installments'],
            'bankWallet' => ['bankWallet'],
            'both' => ['retail', 'installments'],
            _ => null,
          };
    if (rawCategories is! List || rawCategories.isEmpty) return null;

    final names = ReceiptAppCategory.values.asNameMap();
    final categories = <ReceiptAppCategory>{};
    for (final name in rawCategories) {
      final category = names[name];
      if (category == null) return null;
      categories.add(category);
    }
    return ReceiptAllowlistEntry._(appId, categories);
  }

  Map<String, Object?> toSaved() => {
    'appId': appId,
    'categories': [
      for (final category in ReceiptAppCategory.values)
        if (categories.contains(category)) category.name,
    ],
  };
}

enum ReceiptScreeningPath {
  purchase,
  installments,
  distinguishReceipt,
  paymentEvidence,
}

enum ScreenEvidence {
  purchaseReceipt,
  installmentPlan,
  installmentPayment,
  paymentConfirmation,
  transferConfirmation,
  refundConfirmation,
  inconclusive,
  unrelated,
  sensitive,
}

enum ReceiptScreeningResult {
  ignore,
  review,
  purchaseEvidence,
  scheduleDraft,
  installmentEvidence,
  reconciliationEvidence,
}

/// An explicitly selected image can use generic Review when there is no saved
/// app association. The caller must supply a verified or selected association.
ReceiptScreeningResult screenManuallySelectedReceipt(
  ReceiptAllowlistEntry? entry,
  ScreenEvidence Function(ReceiptScreeningPath) screen,
) => entry == null
    ? ReceiptScreeningResult.review
    : screenAllowlistedReceipt(entry, screen);

/// Routes evidence without posting any transaction. Multi-category entries
/// use a single light distinction before suggesting the relevant Review flow.
ReceiptScreeningResult screenAllowlistedReceipt(
  ReceiptAllowlistEntry? entry,
  ScreenEvidence Function(ReceiptScreeningPath) screen,
) {
  if (entry == null) return ReceiptScreeningResult.ignore;

  final categories = entry.categories;
  final path = categories.length > 1
      ? ReceiptScreeningPath.distinguishReceipt
      : switch (categories.single) {
          ReceiptAppCategory.retail => ReceiptScreeningPath.purchase,
          ReceiptAppCategory.installments => ReceiptScreeningPath.installments,
          ReceiptAppCategory.bankWallet => ReceiptScreeningPath.paymentEvidence,
        };
  final retail = categories.contains(ReceiptAppCategory.retail);
  final installments = categories.contains(ReceiptAppCategory.installments);
  final wallet = categories.contains(ReceiptAppCategory.bankWallet);

  return switch (screen(path)) {
    ScreenEvidence.unrelated ||
    ScreenEvidence.sensitive => ReceiptScreeningResult.ignore,
    ScreenEvidence.purchaseReceipt when retail =>
      ReceiptScreeningResult.purchaseEvidence,
    ScreenEvidence.installmentPlan when installments =>
      ReceiptScreeningResult.scheduleDraft,
    ScreenEvidence.installmentPayment when installments =>
      ReceiptScreeningResult.installmentEvidence,
    ScreenEvidence.paymentConfirmation ||
    ScreenEvidence.transferConfirmation ||
    ScreenEvidence.refundConfirmation when wallet =>
      ReceiptScreeningResult.reconciliationEvidence,
    _ => ReceiptScreeningResult.review,
  };
}
