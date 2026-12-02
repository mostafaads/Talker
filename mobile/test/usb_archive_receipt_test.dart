import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker/archive_client.dart';
import 'package:talker/usb_archive_receipt.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'only the pinned signer and exact manifest can verify an offline receipt',
    () async {
      final manifest = ArchiveManifest(
        '6e7e361b-3aff-4bdc-9940-9d30aa530772',
        'b5286a25-ff4a-4732-bc29-91a3ce720234',
        37,
        '4901ec6bbecc6dc2aaa3706ae1e1c788a699ebdb9cc96261299f2bcdf21d287b',
      );
      final trustedId = 'a' * 64;
      final key = Uint8List.fromList([1, 7]);
      final signature = Uint8List.fromList([3, 5]);
      String payload({String? keyId, Map<String, Object>? fields}) =>
          const JsonEncoder.withIndent('  ').convert({
            'type': 'talker.usb.receipt.v1',
            'key_id': keyId ?? trustedId,
            'receipt': {
              'verified_at': '2026-12-02T12:00:00Z',
              'manifest': fields ?? manifest.toJson(),
            },
          });
      String envelope(String raw, {bool unsigned = false}) => jsonEncode({
        'payload_b64': base64Encode(utf8.encode(raw)),
        if (!unsigned) 'signature_b64': base64Encode(signature),
      });
      const channel = MethodChannel('test.talker/usb-receipt');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var nativeCalls = 0;
      var nativeVerified = true;
      messenger.setMockMethodCallHandler(channel, (call) async {
        nativeCalls++;
        expect(call.method, 'verifyUsbArchiveSignature');
        expect(call.arguments['keyId'], trustedId);
        expect(call.arguments['publicKey'], key);
        expect(call.arguments['payload'], utf8.encode(payload()));
        expect(call.arguments['signature'], signature);
        return nativeVerified;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      Future<DateTime?> verify(String input) => verifyUsbArchiveReceipt(
        envelope: input,
        expected: manifest,
        trustedKeyId: trustedId,
        trustedPublicKey: key,
        channel: channel,
      );
      expect(await verify(envelope(payload(), unsigned: true)), isNull);
      expect(await verify(envelope(payload(keyId: 'b' * 64))), isNull);
      for (final field in manifest.toJson().keys) {
        expect(
          await verify(
            envelope(payload(fields: {...manifest.toJson(), field: 'changed'})),
          ),
          isNull,
        );
      }
      expect(nativeCalls, 0);
      nativeVerified = false;
      expect(await verify(envelope(payload())), isNull);
      nativeVerified = true;
      expect(await verify(envelope(payload())), DateTime.utc(2026, 12, 2, 12));
      expect(nativeCalls, 2);
    },
  );

  test(
    'a batch accepts only a complete set of matching signed member receipts',
    () async {
      final first = ArchiveManifest(
        '6e7e361b-3aff-4bdc-9940-9d30aa530772',
        'b5286a25-ff4a-4732-bc29-91a3ce720234',
        37,
        'a' * 64,
      );
      final second = ArchiveManifest(
        '33333333-3333-4333-8333-333333333333',
        '44444444-4444-4444-8444-444444444444',
        10,
        'b' * 64,
      );
      const batchId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
      const channel = MethodChannel('test.talker/usb-batch');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => true);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final key = Uint8List.fromList([1, 2]);
      final keyId = 'c' * 64;
      String receipt(ArchiveManifest manifest) => jsonEncode({
        'payload_b64': base64Encode(
          utf8.encode(
            jsonEncode({
              'type': 'talker.usb.receipt.v1',
              'key_id': keyId,
              'receipt': {
                'manifest': manifest.toJson(),
                'verified_at': '2026-12-02T12:00:00Z',
              },
            }),
          ),
        ),
        'signature_b64': 'AQ==',
      });
      expect(
        () => UsbArchiveBatch(batchId, [first, first]),
        throwsFormatException,
      );
      final source = [first, second];
      final batch = UsbArchiveBatch(batchId, source);
      source.clear();
      expect(
        UsbArchiveBatch.fromJson(jsonEncode(batch.toJson())).toJson(),
        batch.toJson(),
      );
      expect(
        () => UsbArchiveBatch.fromJson(
          jsonEncode({...batch.toJson(), 'members': []}),
        ),
        throwsFormatException,
      );

      expect(batch.toJson(), {
        'type': 'talker.usb.batch.v1',
        'batch_id': batchId,
        'members': [first.toJson(), second.toJson()],
      });
      Future<bool> verify(Map<String, String> files) =>
          batch.verifyReturnedReceipts(
            files: files,
            trustedKeyId: keyId,
            trustedPublicKey: key,
            channel: channel,
          );
      final entries = {
        '${first.transferId}.receipt.json': receipt(first),
        '${second.transferId}.receipt.json': receipt(second),
      };
      expect(await verify(entries), isTrue);
      expect(await verify({entries.keys.first: entries.values.first}), isFalse);
      expect(
        await verify({...entries, 'unexpected.receipt.json': receipt(first)}),
        isFalse,
      );
      expect(
        await verify({...entries, entries.keys.last: receipt(first)}),
        isFalse,
      );
    },
  );
}
