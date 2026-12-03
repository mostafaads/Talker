import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:talker/archive_client.dart';

void main() {
  test('resumes the approved image at the desktop checkpoint', () async {
    final folder = await Directory.systemTemp.createTemp('talker-archive-');
    addTearDown(() => folder.delete(recursive: true));
    const chunkSize = 1024 * 1024;
    final image = await File(
      '${folder.path}/synthetic.jpg',
    ).writeAsBytes(List<int>.filled(chunkSize + 3, 42));
    final manifest = ArchiveManifest(
      'd76ad980-8725-440e-8d27-aaab8b874111',
      'd76ad980-8725-440e-8d27-aaab8b874222',
      chunkSize + 3,
      List<String>.filled(64, 'a').join(),
    );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    const token = 'synthetic-archive-token-aaaaaaaaaaaaaa';
    final endpoint = Uri.parse('http://127.0.0.1:${server.port}');
    const receiptTime = '2026-12-01T05:00:00Z';
    var offset = 0;
    var registrations = 0;
    var networkAllowed = true;
    var differentReceipt = true;
    final chunkOffsets = <int>[];
    server.listen((request) async {
      expect(
        request.headers.value(HttpHeaders.authorizationHeader),
        'Bearer $token',
      );
      final response = request.response;
      final text = <String, Object?>{};
      if (request.method == 'POST' && request.uri.path.endsWith('/transfers')) {
        final supplied = jsonDecode(await utf8.decoder.bind(request).join());
        expect(supplied, manifest.toJson());
        response.statusCode = registrations++ == 0 ? 201 : 200;
      } else if (request.method == 'PATCH') {
        final requested = int.parse(request.uri.queryParameters['offset']!);
        final buf = await request.fold<List<int>>(
          [],
          (all, part) => all..addAll(part),
        );
        expect(requested, offset);
        expect(buf, everyElement(42));
        chunkOffsets.add(requested);
        offset += buf.length;
        if (offset == chunkSize) networkAllowed = false;
      } else {
        expect(request.uri.path, endsWith('/finish'));
        expect(offset, manifest.bytes);
        text['receipt'] = {
          'manifest': {
            ...manifest.toJson(),
            if (differentReceipt) 'byte_count': manifest.bytes + 1,
          },
          'verified_at': receiptTime,
        };
      }
      text['next_offset'] = offset;
      response.write(jsonEncode(text));
      await response.close();
    });

    ArchiveClient client() => ArchiveClient(
      endpoint: endpoint,
      token: token,
      canTransfer: () async => networkAllowed,
      syntheticLoopback: true,
    );
    await expectLater(
      client().upload(image, manifest),
      throwsA(isA<ArchiveException>()),
    );
    expect(chunkOffsets, [0]);
    networkAllowed = true;
    await expectLater(
      client().upload(image, manifest),
      throwsA(isA<ArchiveException>()),
    );
    expect(chunkOffsets, [0, chunkSize]);
    differentReceipt = false;
    expect(await client().upload(image, manifest), DateTime.parse(receiptTime));
    expect(chunkOffsets, [0, chunkSize]);
    expect(registrations, 3);
    expect(await image.length(), manifest.bytes);
  });
}
