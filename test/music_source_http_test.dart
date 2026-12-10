import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/sources/lx_http.dart';

import 'qq_test_support.dart';

void main() {
  // A transient GET can retry twice, while the third successful response remains readable by the script.
  test('source HTTP retries transient GET within its budget', () async {
    final fake = QqHttpFake();
    fake.respond = (_) => fake.requests.length < 3
        ? ResponseBody.fromString('unavailable', 503)
        : QqHttpFake.json({'url': 'https://audio.example/test.mp3'});
    final waits = <Duration>[];
    final http = LxHttp(
      client: Dio()..httpClientAdapter = fake,
      delay: (d) async => waits.add(d),
    );
    final result = await http.request(
      'https://source.example/url',
      {},
      CancelToken(),
    );
    expect((result['body'] as Map)['url'], 'https://audio.example/test.mp3');
    expect(fake.requests, hasLength(3));
    expect(waits, [
      const Duration(milliseconds: 250),
      const Duration(milliseconds: 750),
    ]);
    fake.requests.clear();
    fake.respond = (_) => ResponseBody.fromString('unavailable', 503);
    expect(
      (await http.request(
        'https://source.example/url',
        {},
        CancelToken(),
      ))['statusCode'],
      503,
    );
    expect(fake.requests, hasLength(3));
  });

  // Source authorization failures and POSTs must be delivered once rather than retried as GETs.
  test('source HTTP never retries POST or unauthorized GET', () async {
    for (final pair in [('POST', 503), ('GET', 401), ('GET', 403)]) {
      final fake = QqHttpFake()
        ..respond = (_) => ResponseBody.fromString('{}', pair.$2);
      final http = LxHttp(
        client: Dio()..httpClientAdapter = fake,
        delay: (_) async => fail('unexpected retry'),
      );
      final result = await http.request('https://source.example/url', {
        'method': pair.$1,
      }, CancelToken());
      expect(result['statusCode'], pair.$2);
      expect(fake.requests, hasLength(1));
    }
  });

  // Cancelling during backoff must prevent a new transport call.
  test('source HTTP cancellation stops a pending GET retry', () async {
    final fake = QqHttpFake()
      ..respond = (_) => ResponseBody.fromString('{}', 503);
    final cancel = CancelToken();
    final http = LxHttp(
      client: Dio()..httpClientAdapter = fake,
      delay: (_) async => cancel.cancel(),
    );
    await expectLater(
      http.request('https://source.example/url', {}, cancel),
      throwsA(isA<MusicFailure>()),
    );
    expect(fake.requests, hasLength(1));
  });

  // An oversized script response must stop consuming bytes at the size limit instead of buffering the entire download.
  test('source HTTP bounds streaming response memory', () async {
    var chunks = 0;
    Stream<Uint8List> large() async* {
      for (var i = 0; i < 20; i++) {
        chunks++;
        yield Uint8List(1024 * 1024);
      }
    }

    final fake = QqHttpFake()..respond = (_) => ResponseBody(large(), 200);
    final http = LxHttp(client: Dio()..httpClientAdapter = fake);
    await expectLater(
      http.request('https://source.example/script', {
        'binary': true,
      }, CancelToken()),
      throwsA(isA<MusicFailure>()),
    );
    expect(chunks, lessThan(20));
    expect(fake.requests, hasLength(1));
  });
}
