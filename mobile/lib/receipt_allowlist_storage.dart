import 'dart:convert';
import 'dart:io';

import 'allowlist_source_type.dart';

/// Storage for explicit picker choices. The caller supplies a private directory.
class ReceiptAllowlistStorage {
  const ReceiptAllowlistStorage(this.directory);

  final Directory directory;

  Future<ReceiptAllowlistEntry?> read(String appId) async {
    try {
      final values = jsonDecode(await _file(appId).readAsString());
      if (values is! Map<String, Object?> || values['appId'] != appId) {
        return null;
      }
      return ReceiptAllowlistEntry.fromSaved(values);
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// Acknowledges the picker draft only after replacing the saved entry.
  Future<bool> save(Map<String, Object?> values) async {
    final entry = ReceiptAllowlistEntry.fromSaved(values);
    if (entry == null) return false;

    await directory.create(recursive: true);
    final staging = await directory.createTemp('pending-');
    try {
      final file = File('${staging.path}${Platform.pathSeparator}entry.json');
      await file.writeAsString(jsonEncode(entry.toSaved()), flush: true);
      await file.rename(_file(entry.appId).path);
      return true;
    } finally {
      try {
        await staging.delete(recursive: true);
      } on FileSystemException {
        // An orphaned staging directory cannot affect subsequent reads.
      }
    }
  }

  File _file(String appId) {
    final key = base64UrlEncode(utf8.encode(appId));
    return File('${directory.path}${Platform.pathSeparator}$key.json');
  }
}
