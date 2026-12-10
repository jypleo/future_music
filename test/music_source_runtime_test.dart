import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/models/music_source.dart';
import 'package:mygo_music_mobile/core/sources/lx_http.dart';
import 'package:mygo_music_mobile/core/sources/lx_runtime.dart';

import 'qq_test_support.dart';

const syntheticSource = r'''
/*!
 * @name Test music source
 * @version 1
 */
const {on,send,request,EVENT_NAMES,utils} = lx;
on(EVENT_NAMES.request, ({source,info}) => new Promise((resolve,reject) => {
  request('https://source.example/music?source='+source+'&id='+info.musicInfo.songmid+'&quality='+info.type,
    {method:'GET',headers:{'X-Test':utils.crypto.md5('test')}},
    (error,response) => error ? reject(error) : resolve(response.body.url));
}));
send(EVENT_NAMES.inited,{status:true,sources:{
  wy:{type:'music',actions:['musicUrl'],qualitys:['128k','320k','flac']},
  tx:{type:'music',actions:['musicUrl'],qualitys:['128k','320k','flac']},
  kg:{type:'music',actions:['musicUrl'],qualitys:['128k']},
}});
''';

void main() {
  // A real JS handler must cross the callback HTTP bridge and retain LX song IDs and qualities without account headers.
  test('LX executes a source event with separate callback HTTP', () async {
    final fake = QqHttpFake()
      ..respond = (r) {
        expect(r.uri.queryParameters, {
          'source': 'tx',
          'id': 'song-mid',
          'quality': 'flac',
        });
        expect(r.headers['X-Test'], '098f6bcd4621d373cade4e832627b4f6');
        expect(r.headers.keys.any((v) => v.toLowerCase() == 'cookie'), isFalse);
        return QqHttpFake.json({'url': 'https://audio.example/complete.flac'});
      };
    final runtime = await LxRuntime.load(
      SourceScript(syntheticSource),
      http: LxHttp(client: Dio()..httpClientAdapter = fake),
    );
    addTearDown(runtime.dispose);
    expect(runtime.capabilities.qualities.keys, unorderedEquals(['wy', 'tx']));
    final url = await runtime.musicUrl('tx', 'flac', {'songmid': 'song-mid'});
    expect(url.host, 'audio.example');
    expect(fake.requests, hasLength(1));
  });

  // The user-provided script must run unchanged against fake HTTP, including its initialization update check.
  test(
    'provided LX source registers and resolves both supported platforms',
    () async {
      final script = SourceScript(
        await File('assets/music_sources/lx-music-source-paid-1794297286273.js')
            .readAsString(),
      );
      final fake = QqHttpFake()
        ..respond = (r) {
          if (r.uri.path.endsWith('/script')) {
            return QqHttpFake.json({'code': 200});
          }
          expect(r.headers['X-API-Key'], isNotEmpty);
          expect(r.uri.queryParameters['songId'], 'example-mid');
          expect(r.uri.queryParameters['quality'], 'flac');
          return QqHttpFake.json({
            'code': 200,
            'url': 'https://audio.example/complete.flac',
          });
        };
      final runtime = await LxRuntime.load(
        script,
        http: LxHttp(client: Dio()..httpClientAdapter = fake),
      );
      addTearDown(runtime.dispose);
      for (final source in ['wy', 'tx']) {
        expect(
          (await runtime.musicUrl(source, 'flac', {
            'songmid': 'example-mid',
          })).host,
          'audio.example',
        );
      }
    },
    skip:
        Platform.environment['PRIVATE_MUSIC_SOURCE_TESTS'] != '1' ||
        !File('assets/music_sources/lx-music-source-paid-1794297286273.js')
            .existsSync(),
  );

  // Some real source responses use HTTP CDN URLs; normalize to HTTPS without silently selecting a lower quality.
  test('LX upgrades media CDN URLs to HTTPS', () async {
    final fake = QqHttpFake()
      ..respond = (_) =>
          QqHttpFake.json({'url': 'http://audio.example/complete.flac'});
    final runtime = await LxRuntime.load(
      SourceScript(syntheticSource),
      http: LxHttp(client: Dio()..httpClientAdapter = fake),
    );
    addTearDown(runtime.dispose);
    final url = await runtime.musicUrl('wy', 'flac', {'songmid': '123'});
    expect(url.scheme, 'https');
    expect(url.host, 'audio.example');
    expect(url.path, '/complete.flac');
    expect(fake.requests, hasLength(1));
  });

  // An inited event followed by a top-level exception must not commit a broken replacement.
  test('LX rejects a script that throws after announcing readiness', () async {
    await expectLater(
      LxRuntime.load(
        SourceScript('$syntheticSource\nthrow new Error("broken");'),
      ),
      throwsA(isA<MusicFailure>()),
    );
  });

  // CPU-bound imported scripts must be interrupted instead of freezing the app isolate.
  test('LX rejects an endless initialization loop', () async {
    await expectLater(
      LxRuntime.load(SourceScript('/*!\n * @name endless\n */\nwhile(true){}')),
      throwsA(isA<MusicFailure>()),
    );
  });

  // Disposing the source must reject a pending URL and cancel its transport rather than returning a late result.
  test('LX disposal cancels pending resolution', () async {
    final reached = Completer<void>(), reply = Completer<ResponseBody>();
    final fake = QqHttpFake()
      ..respond = (r) {
        reached.complete();
        return reply.future;
      };
    final runtime = await LxRuntime.load(
      SourceScript(syntheticSource),
      http: LxHttp(client: Dio()..httpClientAdapter = fake),
    );
    final result = runtime.musicUrl('wy', '128k', {'songmid': '123'});
    final failed = expectLater(result, throwsA(isA<MusicFailure>()));
    await reached.future;
    await runtime.dispose();
    reply.complete(QqHttpFake.json({'url': 'https://audio.example/late.mp3'}));
    await failed;
  });
}
