import 'allowlist_source_type.dart';

/// One proposed picker change, detached from the saved allowlist.
class AllowlistPickerDraft {
  const AllowlistPickerDraft.add(this.appId) : categories = const {};

  AllowlistPickerDraft.edit(ReceiptAllowlistEntry entry)
    : this._(entry.appId, entry.categories);

  const AllowlistPickerDraft._(this.appId, this.categories);

  final String appId;
  final Set<ReceiptAppCategory> categories;

  AllowlistPickerDraft select(Set<ReceiptAppCategory> categories) =>
      AllowlistPickerDraft._(appId, Set.unmodifiable(categories));

  /// Make the proposed categories available only after the write is confirmed.
  Future<ReceiptAllowlistEntry?> commit(
    Future<bool> Function(Map<String, Object?> values) save,
  ) async {
    final entry = ReceiptAllowlistEntry.fromSaved({
      'appId': appId,
      'categories': [for (final category in categories) category.name],
    });
    if (entry == null) return null;
    try {
      return await save(entry.toSaved()) ? entry : null;
    } on Exception {
      return null;
    }
  }
}
