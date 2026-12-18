enum ReceiptSourceType { payInFull, installmentProvider, both, bankWallet }

/// A picker entry is committed only after an explicit source type selection.
class ReceiptAllowlistEntry {
  const ReceiptAllowlistEntry({required this.appId, required this.sourceType});

  final String appId;
  final ReceiptSourceType sourceType;

  static ReceiptAllowlistEntry? fromSaved(Map<String, Object?> values) {
    final appId = values['appId'];
    final rawType = values['sourceType'];
    if (appId is! String || appId.trim().isEmpty || rawType is! String) {
      return null;
    }
    final type = ReceiptSourceType.values.asNameMap()[rawType];
    return type == null
        ? null
        : ReceiptAllowlistEntry(appId: appId, sourceType: type);
  }

  Map<String, String> toSaved() => {
    'appId': appId,
    'sourceType': sourceType.name,
  };

  ReceiptAllowlistEntry withSourceType(ReceiptSourceType type) =>
      ReceiptAllowlistEntry(appId: appId, sourceType: type);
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
  installmentEvidence,
  reconciliationEvidence,
}

/// The caller supplies a lightweight synthetic screen result. All evidence
/// outcomes are suggestions for intake, with no transaction posting.
ReceiptScreeningResult screenAllowlistedReceipt(
  ReceiptAllowlistEntry? entry,
  ScreenEvidence Function(ReceiptScreeningPath) screen,
) {
  if (entry == null || entry.appId.trim().isEmpty) {
    return ReceiptScreeningResult.ignore;
  }
  final type = entry.sourceType;
  final path = switch (type) {
    ReceiptSourceType.payInFull => ReceiptScreeningPath.purchase,
    ReceiptSourceType.installmentProvider => ReceiptScreeningPath.installments,
    ReceiptSourceType.both => ReceiptScreeningPath.distinguishReceipt,
    ReceiptSourceType.bankWallet => ReceiptScreeningPath.paymentEvidence,
  };
  return switch (screen(path)) {
    ScreenEvidence.unrelated ||
    ScreenEvidence.sensitive => ReceiptScreeningResult.ignore,
    ScreenEvidence.purchaseReceipt
        when type == ReceiptSourceType.payInFull ||
            type == ReceiptSourceType.both =>
      ReceiptScreeningResult.purchaseEvidence,
    ScreenEvidence.installmentPlan || ScreenEvidence.installmentPayment
        when type == ReceiptSourceType.installmentProvider ||
            type == ReceiptSourceType.both =>
      ReceiptScreeningResult.installmentEvidence,
    ScreenEvidence.paymentConfirmation ||
    ScreenEvidence.transferConfirmation ||
    ScreenEvidence.refundConfirmation
        when type == ReceiptSourceType.bankWallet =>
      ReceiptScreeningResult.reconciliationEvidence,
    _ => ReceiptScreeningResult.review,
  };
}
