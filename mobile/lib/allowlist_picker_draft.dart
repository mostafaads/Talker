import 'allowlist_source_type.dart';

/// One proposed picker change, detached from the saved allowlist.
class AllowlistPickerDraft {
  const AllowlistPickerDraft.add(this.appId) : sourceType = null;

  AllowlistPickerDraft.edit(ReceiptAllowlistEntry entry)
    : this._(entry.appId, entry.sourceType);

  const AllowlistPickerDraft._(this.appId, this.sourceType);

  final String appId;
  final ReceiptSourceType? sourceType;

  AllowlistPickerDraft select(ReceiptSourceType type) =>
      AllowlistPickerDraft._(appId, type);

  /// The save boundary must acknowledge a committed write before its entry
  /// becomes available to a trigger. A failed edit leaves the proposal private.
  Future<ReceiptAllowlistEntry?> commit(
    Future<bool> Function(Map<String, String> values) save,
  ) async {
    final entry = ReceiptAllowlistEntry.fromSaved({
      'appId': appId,
      'sourceType': sourceType?.name,
    });
    if (entry == null) return null;
    try {
      return await save(entry.toSaved()) ? entry : null;
    } on Exception {
      return null;
    }
  }
}
