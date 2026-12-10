import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/core/network/artwork_image.dart';
import 'package:mygo_music_mobile/core/network/netease_headers.dart';

void main() {
  // Regression: adding headers left Dart's User-Agent in place and CDN returned 403.
  test(
    'artwork requests replace the default user agent instead of appending',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final served = server.first.then((request) async {
        expect(request.headers[HttpHeaders.userAgentHeader], [
          neteaseUserAgent,
        ]);
        expect(
          request.headers.value(HttpHeaders.refererHeader),
          'https://music.163.com/',
        );
        request.response.add([1, 2, 3]);
        await request.response.close();
      });
      final bytes = await fetchArtwork(
        Uri.parse('http://127.0.0.1:${server.port}/cover'),
      );
      await served;
      expect(bytes, [1, 2, 3]);
    },
  );

  // Network failures show a generic error without exposing the requested media URL.
  test('artwork failures redact media URLs', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final served = server.first.then((request) async {
      request.response.statusCode = 403;
      await request.response.close();
    });
    await expectLater(
      fetchArtwork(
        Uri.parse('http://127.0.0.1:${server.port}/private-artwork'),
      ),
      throwsA(
        isA<ArtworkFailure>().having(
          (e) => e.toString().contains('private-artwork'),
          'redacts path',
          false,
        ),
      ),
    );
    await served;
  });
}
