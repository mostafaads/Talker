import 'dart:convert';
import 'dart:typed_data';

class UsbDesktopIdentity {
  UsbDesktopIdentity._(this.keyId, this.publicKey);

  final String keyId;
  final Uint8List publicKey;

  static UsbDesktopIdentity? parse(String text) {
    if (text.length > 4096) return null;
    try {
      final value = jsonDecode(text);
      if (value is! Map ||
          value.length != 3 ||
          value['type'] != 'talker.usb.identity.v1') {
        return null;
      }
      final id = value['key_id'];
      final encoded = value['spki_b64'];
      if (id is! String ||
          !RegExp(r'^[0-9a-f]{64}$').hasMatch(id) ||
          encoded is! String) {
        return null;
      }
      final bytes = base64Decode(encoded);
      if (bytes.isEmpty ||
          bytes.length > 256 ||
          base64Encode(bytes) != encoded) {
        return null;
      }
      return UsbDesktopIdentity._(id, bytes);
    } on FormatException {
      return null;
    }
  }

  String get fingerprint => formatFingerprint(keyId);

  static String formatFingerprint(String id) =>
      RegExp('.{4}').allMatches(id).map((group) => group.group(0)).join(' ');
}
