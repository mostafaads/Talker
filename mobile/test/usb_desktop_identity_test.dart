import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:talker/usb_desktop_identity.dart';

void main() {
  test(
    'reads the desktop public-only format and groups the full fingerprint',
    () {
      final fixture = File(
        '../tests/fixtures/usb_desktop_identity.json',
      ).readAsStringSync();
      final expected = jsonDecode(fixture) as Map;
      final identity = UsbDesktopIdentity.parse(fixture)!;
      expect(identity.keyId, expected['key_id']);
      expect(identity.publicKey, base64Decode(expected['spki_b64'] as String));
      expect(identity.fingerprint.split(' '), hasLength(16));
      expect(identity.fingerprint.replaceAll(' ', ''), identity.keyId);
      expect(
        UsbDesktopIdentity.parse(
          jsonEncode({...expected, 'private_key': 'invalid'}),
        ),
        isNull,
      );
      expect(
        UsbDesktopIdentity.parse(
          jsonEncode({...expected, 'spki_b64': 'AAAA\n'}),
        ),
        isNull,
      );
    },
  );
}
