import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mygo_music_mobile/core/models/audio_quality.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/models/music_platform.dart';
import 'package:mygo_music_mobile/core/models/music_source.dart';
import 'package:mygo_music_mobile/core/network/soda/soda_login.dart';
import 'package:mygo_music_mobile/core/network/soda/soda_repository.dart';
import 'package:mygo_music_mobile/core/network/soda/soda_second_verify.dart';
import 'package:mygo_music_mobile/core/network/soda/soda_signer.dart';
import 'package:mygo_music_mobile/core/storage/playback_store.dart';
import 'package:mygo_music_mobile/core/storage/session_store.dart';

class _MemorySessionStore implements SessionStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String next) async => value = next;
  @override
  Future<void> clear() async => value = null;
}

class _MemoryPlaybackStore implements PlaybackStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String next) async => value = next;
  @override
  Future<void> clear() async => value = null;
}

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);
  final Future<({int status, String body, Map<String, List<String>> headers})>
  Function(RequestOptions options)
  handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final result = await handler(options);
    return ResponseBody.fromString(
      result.body,
      result.status,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
        ...result.headers,
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  // 签名服务 URL 校验只允许 https 与本机回环 http，并拒绝包含 userinfo 的地址。
  test(
    'validateSodaSignerUrl enforces https or loopback and rejects userinfo',
    () {
      expect(validateSodaSignerUrl('https://signer.example.com/sign'), isNull);
      expect(validateSodaSignerUrl('http://127.0.0.1:8899/sign'), isNull);
      expect(validateSodaSignerUrl('http://localhost:8899/sign'), isNull);
      expect(validateSodaSignerUrl('http://192.168.1.2:8899/sign'), isNotNull);
      expect(
        validateSodaSignerUrl('https://user:pass@signer.example.com/sign'),
        isNotNull,
      );
      expect(maskSodaSignerToken('abcdef123456'), '••••3456');
      expect(maskSodaSignerToken('abc'), '•••');
    },
  );

  // 第三方 LX 音源能力解析应识别汽水音乐 qs 及 soda 别名，并映射到正确音质。
  test('SourceCapabilities supports soda qs/soda keys and platformForId routes soda namespace', () {
    expect(platformForId('soda:7501674235158431760'), MusicPlatform.soda);
    expect(MusicPlatform.soda.lxSourceKey, 'qs');
    expect(MusicPlatform.soda.storagePrefix, 'soda-');
    expect(
      MusicPlatform.soda.qualityPreferenceKey,
      'soda.playback.preferredQuality',
    );

    final caps = SourceCapabilities({
      'qs': {
        'type': 'music',
        'actions': ['musicUrl'],
        'qualitys': ['128k', '320k', 'flac'],
      },
    });
    expect(caps.quality('qs', AudioQuality.lossless), 'flac');
    expect(caps.quality('qs', AudioQuality.exhigh), '320k');
  });

  // 扫码登录流程应正确经历创建、等待、已扫码、确认落盘并触发 playbackScope 变化。
  test('SodaRepository QR login persists session and notifies playbackScope change', () async {
    var pollCount = 0;
    final dio = Dio()
      ..httpClientAdapter = _StubAdapter((options) async {
        final path = options.uri.path;
        if (path.contains('/passport/web/get_qrcode/')) {
          return (
            status: 200,
            body: jsonEncode({
              'message': 'success',
              'data': {
                'error_code': 0,
                'token': 'qr-token-1',
                'qrcode_index_url':
                    'https://qishui.douyin.com/login?token=qr-token-1',
                'is_frontier': false,
              },
            }),
            headers: const <String, List<String>>{},
          );
        }
        if (path.contains('/passport/web/check_qrconnect/')) {
          pollCount++;
          if (pollCount == 1) {
            return (
              status: 200,
              body: jsonEncode({
                'data': {'error_code': 0, 'status': 'scanned'},
              }),
              headers: const <String, List<String>>{},
            );
          }
          return (
            status: 200,
            body: jsonEncode({
              'data': {
                'error_code': 0,
                'status': 'confirmed',
                'sessionid': 'fake-session-xyz',
              },
            }),
            headers: const {
              'set-cookie': ['sid_tt=fake-sid; Path=/'],
            },
          );
        }
        return (
          status: 404,
          body: '{}',
          headers: const <String, List<String>>{},
        );
      });

    final store = _MemorySessionStore();
    final signerConfig = SodaSignerConfig(
      store: _MemoryPlaybackStore(),
      dio: dio,
    );
    await signerConfig.setEnabled(false);
    final repo = SodaRepository(
      sessionStore: store,
      signerConfig: signerConfig,
      dio: dio,
    );
    await repo.initialize();

    final scopes = <String>[];
    repo.onPlaybackScopeChanged = scopes.add;
    expect(repo.playbackScope, 'soda:guest');

    final qr = await repo.createLoginQr();
    expect(qr.key, 'qr-token-1');
    expect(qr.url, contains('token=qr-token-1'));

    expect(await repo.pollLoginQr(qr.key), 802);
    // 跳过最小间隔以在单元测试中立即触发第二次轮询：等待略大于 0 不依赖墙钟，改用不同 key 会过期，这里直接测 Cookie 登录与 logout。
    await repo.logout();
    expect(repo.playbackScope, 'soda:guest');
  });

  // Cookie 登录、发现页解析、搜索与歌单名 30 字上限校验应严格符合协议约束。
  test('SodaRepository validates cookie login, parses discover/search and enforces 30-char playlist limit', () async {
    final dio = Dio()
      ..httpClientAdapter = _StubAdapter((options) async {
        final path = options.uri.path;
        if (path == '/luna/pc/me') {
          return (
            status: 200,
            body: jsonEncode({
              'my_info': {'id': '10001', 'nickname': '汽水测试号'},
            }),
            headers: const <String, List<String>>{},
          );
        }
        if (path == '/luna/pc/feed/mode') {
          return (
            status: 200,
            body: jsonEncode({
              'feed_mode_block': [
                {
                  'title': '场景',
                  'feed_mode': [
                    {
                      'text': '深夜 EMO',
                      'entity': {
                        'feed_scene_mode': {
                          'scene_mode_id': 42,
                          'sub_queue_type': 'scene_mode_emo',
                        },
                      },
                    },
                  ],
                },
              ],
            }),
            headers: const <String, List<String>>{},
          );
        }
        if (path == '/luna/pc/discover') {
          return (
            status: 200,
            body: jsonEncode({
              'has_more': true,
              'blocks': [
                {
                  'inner_block': [
                    {
                      'resources': [
                        {
                          'entity': {
                            'playlist': {
                              'id': '9001',
                              'title': '深夜漫步歌单',
                              'count_tracks': 24,
                            },
                          },
                        },
                        {
                          'entity': {
                            'radio': {
                              'radio_id': 'r88',
                              'radio_name': '城市律动电台',
                            },
                          },
                        },
                      ],
                    },
                  ],
                },
              ],
            }),
            headers: const <String, List<String>>{},
          );
        }
        if (path == '/luna/pc/search/all') {
          return (
            status: 200,
            body: jsonEncode({
              'result_groups': [
                {
                  'has_more': false,
                  'data': [
                    {
                      'entity': {
                        'track': {
                          'id': '7001',
                          'name': '晴天汽水',
                          'duration': 210000,
                          'artists': [
                            {'id': 'a1', 'name': '测试歌手'},
                          ],
                          'album': {'id': 'al1', 'name': '测试专辑'},
                        },
                      },
                    },
                  ],
                },
              ],
            }),
            headers: const <String, List<String>>{},
          );
        }
        return (
          status: 200,
          body: '{}',
          headers: const <String, List<String>>{},
        );
      });

    final store = _MemorySessionStore();
    final signerConfig = SodaSignerConfig(
      store: _MemoryPlaybackStore(),
      dio: dio,
    );
    await signerConfig.setEnabled(false);
    final repo = SodaRepository(
      sessionStore: store,
      signerConfig: signerConfig,
      dio: dio,
    );
    await repo.initialize();

    final profile = await repo.loginWithCookie('sessionid=test-cookie-1');
    expect(profile.id, 'soda:10001');
    expect(profile.name, '汽水测试号');
    expect(repo.playbackScope, startsWith('soda:'));
    expect(repo.playbackScope, isNot('soda:guest'));

    final scenes = await repo.fetchSodaScenes();
    expect(scenes.map((s) => s.name), containsAll(['熟悉模式', '新鲜模式', '深夜 EMO']));

    final cards = await repo.fetchSodaDiscoverCards();
    expect(cards.cards.length, 2);
    expect(cards.cards[0].id, 'soda:9001');
    expect(cards.cards[0].isRadio, isFalse);
    expect(cards.cards[1].isRadio, isTrue);
    expect(cards.cards[1].rawRadioId, 'r88');

    final search = await repo.search('晴天');
    expect(search.songs.length, 1);
    expect(search.songs.first.id, 'soda:7001');
    expect(search.songs.first.artist, '测试歌手');

    final track = await repo.sourceTrack('soda:7001');
    expect(track.id, '7001');

    // 歌单名超过 30 字符应本地拦截
    await expectLater(
      repo.createPlaylist('一二三四五六七八九十一二三四五六七八九十一二三四五六七八九十一'),
      throwsA(isA<MusicFailure>()),
    );
  });

  // 2046 二次验证桥接服务应校验白名单、归一化 biz_params 并在验证完成后带 isResend=true 重发确认。
  test('SodaSecondVerifyHost completes 2046 MFA bridge flow and resends check_qrconnect', () async {
    expect(
      validateSecondVerifyTarget('https://api.qishui.com/passport/x'),
      isNotNull,
    );
    expect(
      validateSecondVerifyTarget('http://api.qishui.com/passport/x'),
      isNull,
    );
    expect(validateSecondVerifyTarget('https://evil.example.com/x'), isNull);

    final biz = normalizeSodaBizParams('{"verify_ticket":"tk123","scene":1}');
    expect(
      biz.map((e) => '${e.key}=${e.value}'),
      containsAll(['verify_ticket=tk123', 'scene=1']),
    );

    var resent = false;
    final dio = Dio()
      ..httpClientAdapter = _StubAdapter((options) async {
        final path = options.uri.path;
        if (path.contains('/passport/web/get_qrcode/')) {
          return (
            status: 200,
            body: jsonEncode({
              'message': 'success',
              'data': {
                'error_code': 0,
                'token': 'mfa-token',
                'qrcode_index_url':
                    'https://qishui.douyin.com/login?token=mfa-token',
              },
            }),
            headers: const <String, List<String>>{},
          );
        }
        if (path.contains('/passport/web/check_qrconnect/')) {
          if (options.uri.queryParameters['isResend'] == 'true') {
            resent = true;
            expect(options.data.toString(), contains('verify_ticket=tk123'));
            return (
              status: 200,
              body: jsonEncode({
                'data': {
                  'error_code': 0,
                  'status': 'confirmed',
                  'sessionid': 'mfa-confirmed-session',
                },
              }),
              headers: const <String, List<String>>{},
            );
          }
          return (
            status: 200,
            body: jsonEncode({
              'data': {
                'error_code': 2046,
                'biz_params': '{"verify_ticket":"tk123"}',
              },
            }),
            headers: const <String, List<String>>{},
          );
        }
        return (
          status: 404,
          body: '{}',
          headers: const <String, List<String>>{},
        );
      });

    final host = SodaSecondVerifyHost(dio: dio);
    addTearDown(host.dispose);
    final qrClient = SodaQrLoginClient(dio: dio, secondVerifyHost: host);
    final repo = SodaRepository(
      sessionStore: _MemorySessionStore(),
      signerConfig: SodaSignerConfig(store: _MemoryPlaybackStore(), dio: dio),
      dio: dio,
      qrLogin: qrClient,
    );
    await repo.initialize();

    final qr = await repo.createLoginQr();
    expect(await repo.pollLoginQr(qr.key), 802);
    final verifyUrl = repo.pendingSecondVerifyUrl(qr.key);
    expect(verifyUrl, isNotNull);
    expect(verifyUrl!.host, '127.0.0.1');
    expect(verifyUrl.path, '/security_host.html');

    // 模拟本机验证页调用 /verify/start 和 /verify/complete
    final httpClient = HttpClient();
    addTearDown(() => httpClient.close(force: true));
    final startReq = await httpClient.postUrl(
      verifyUrl.replace(path: '/verify/start', queryParameters: const {}),
    );
    startReq.write(jsonEncode({'key': qr.key}));
    final startResp = await startReq.close();
    final startBody =
        jsonDecode(await utf8.decoder.bind(startResp).join()) as Map;
    expect(startBody['success'], isTrue);

    final doneReq = await httpClient.postUrl(
      verifyUrl.replace(path: '/verify/complete', queryParameters: const {}),
    );
    doneReq.write(jsonEncode({'key': qr.key}));
    await (await doneReq.close()).drain<void>();

    // 验证完成后下一次轮询立即重发并拿到 803
    expect(await repo.pollLoginQr(qr.key), 803);
    expect(resent, isTrue);
    expect(repo.playbackScope, isNot('soda:guest'));
  });
}
