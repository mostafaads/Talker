import 'dart:convert';

import 'package:flutter/services.dart';

import 'archive_client.dart';

class UsbArchiveBatch {
  UsbArchiveBatch(this.id, List<ArchiveManifest> members)
    : members = List.unmodifiable(members) {
    final uuid = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    );
    if (!uuid.hasMatch(id) ||
        members.isEmpty ||
        members.length > 1024 ||
        {for (final member in members) member.transferId}.length !=
            members.length ||
        {for (final member in members) member.evidenceId}.length !=
            members.length) {
      throw const FormatException('Invalid USB archive batch');
    }
  }

  factory UsbArchiveBatch.fromJson(String text) {
    final data = jsonDecode(text);
    if (!_hasKeys(data, const {'type', 'batch_id', 'members'})) {
      throw const FormatException('Invalid USB batch');
    }
    final record = data as Map;
    final raw = record['members'];
    final id = record['batch_id'];
    if (record['type'] != 'talker.usb.batch.v1' ||
        id is! String ||
        raw is! List ||
        raw.isEmpty ||
        raw.length > 1024) {
      throw const FormatException('Invalid USB batch');
    }
    final members = <ArchiveManifest>[];
    for (final field in raw) {
      if (!_hasKeys(field, const {
        'transfer_id',
        'evidence_id',
        'byte_count',
        'sha256',
      })) {
        throw const FormatException('Invalid USB manifest');
      }
      final entry = field as Map;
      final transfer = entry['transfer_id'];
      final evidence = entry['evidence_id'];
      final length = entry['byte_count'];
      final hash = entry['sha256'];
      if (transfer is! String ||
          evidence is! String ||
          length is! int ||
          hash is! String) {
        throw const FormatException('Invalid USB manifest');
      }
      members.add(ArchiveManifest(transfer, evidence, length, hash));
    }
    return UsbArchiveBatch(id, members);
  }

  final String id;
  final List<ArchiveManifest> members;

  Map<String, Object> toJson() => {
    'type': 'talker.usb.batch.v1',
    'batch_id': id,
    'members': [for (final member in members) member.toJson()],
  };

  Future<bool> verifyReturnedReceipts({
    required Map<String, String> files,
    required String trustedKeyId,
    required Uint8List trustedPublicKey,
    required MethodChannel channel,
  }) async {
    if (files.length != members.length) return false;
    for (final member in members) {
      final envelope = files['${member.transferId}.receipt.json'];
      if (envelope == null) return false;
      final result = await verifyUsbArchiveReceipt(
        envelope: envelope,
        expected: member,
        trustedKeyId: trustedKeyId,
        trustedPublicKey: trustedPublicKey,
        channel: channel,
      );
      if (result == null) return false;
    }
    return true;
  }
}

Future<DateTime?> verifyUsbArchiveReceipt({
  required String envelope,
  required ArchiveManifest expected,
  required String trustedKeyId,
  required Uint8List trustedPublicKey,
  required MethodChannel channel,
}) async {
  if (envelope.length > 8192 ||
      !RegExp(r'^[0-9a-f]{64}$').hasMatch(trustedKeyId) ||
      trustedPublicKey.isEmpty ||
      trustedPublicKey.length > 256) {
    return null;
  }
  try {
    final signed = jsonDecode(envelope);
    if (!_hasKeys(signed, const {'payload_b64', 'signature_b64'})) return null;
    final outer = signed as Map;
    final payload = _decode(outer['payload_b64'], 4096);
    final signature = _decode(outer['signature_b64'], 80);
    if (payload == null || signature == null) return null;
    final data = jsonDecode(utf8.decode(payload));
    if (!_hasKeys(data, const {'type', 'key_id', 'receipt'})) return null;
    final document = data as Map;
    if (document['type'] != 'talker.usb.receipt.v1' ||
        document['key_id'] != trustedKeyId) {
      return null;
    }
    final receipt = document['receipt'];
    if (!_hasKeys(receipt, const {'manifest', 'verified_at'})) return null;
    final fields = (receipt as Map)['manifest'];
    final manifest = expected.toJson();
    if (!_hasKeys(fields, manifest.keys.toSet()) ||
        (fields as Map)['byte_count'] is! int ||
        manifest.entries.any((field) => fields[field.key] != field.value)) {
      return null;
    }
    final timestamp = receipt['verified_at'];
    final verifiedAt = timestamp is String
        ? DateTime.tryParse(timestamp)
        : null;
    if (verifiedAt == null || !verifiedAt.isUtc) return null;
    final verified = await channel
        .invokeMethod<bool>('verifyUsbArchiveSignature', {
          'publicKey': trustedPublicKey,
          'keyId': trustedKeyId,
          'payload': payload,
          'signature': signature,
        });
    return verified == true ? verifiedAt : null;
  } on FormatException {
    return null;
  } on PlatformException {
    return null;
  }
}

bool _hasKeys(Object? value, Set<String> keys) =>
    value is Map &&
    value.length == keys.length &&
    value.keys.every(keys.contains);

Uint8List? _decode(Object? data, int limit) {
  if (data is! String || data.isEmpty) return null;
  final value = base64Decode(data);
  return value.length <= limit && base64Encode(value) == data ? value : null;
}
