import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/providers.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/models/audio_quality.dart';
import 'package:mygo_music_mobile/core/models/radio.dart';
import 'package:mygo_music_mobile/core/network/netease_repository.dart';
import 'package:mygo_music_mobile/core/storage/session_store.dart';
import 'package:mygo_music_mobile/features/library/library_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pointycastle/export.dart';

class _SessionStore implements SessionStore {
  String? value;
  Completer<void>? blockedWrite;
  final writeStarted = Completer<void>();
  @override
  Future<String?> read() async => value;
  @override
  Future<void> clear() async {
    value = null;
  }

  @override
  Future<void> write(String next) async {
    if (!writeStarted.isCompleted) writeStarted.complete();
    await blockedWrite?.future;
    value = next;
  }
}

class _LiveHttpOverrides extends HttpOverrides {}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);
  final FutureOr<ResponseBody> Function(RequestOptions) respond;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => respond(options);
  @override
  void close({bool force = false}) {}
}

ResponseBody _body(
  Map<String, dynamic> data, {
  int status = 200,
  Map<String, List<String>>? headers,
}) => ResponseBody.fromString(
  jsonEncode(data),
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
    ...?headers,
  },
);

NeteaseRepository _repository(_SessionStore storage, _Adapter adapter) =>
    NeteaseRepository(
      client: Dio()..httpClientAdapter = adapter,
      storage: storage,
    );

Map<String, dynamic> _eapiPayload(RequestOptions request) {
  final hex = (request.data as Map)['params'] as String;
  final bytes = Uint8List.fromList([
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);
  final cipher = ECBBlockCipher(AESEngine())
    ..init(false, KeyParameter(utf8.encode('e82ckenh8dichen8')));
  final plain = Uint8List(bytes.length);
  for (var offset = 0; offset < bytes.length; offset += 16) {
    cipher.processBlock(bytes, offset, plain, offset);
  }
  final fields = utf8
      .decode(plain.sublist(0, plain.length - plain.last))
      .split('-36cd479b6b5-');
  expect(fields.first, '/api/${request.uri.path.substring(6)}');
  return jsonDecode(fields[1]) as Map<String, dynamic>;
}

void main() {
  // QR creation used a non-retried POST, so a cold connection failure required a second tap on both mobile platforms.
  test(
    'QR key GET recovers the first connection failure in one call',
    () async {
      var attempts = 0;
      final delays = <Duration>[];
      final repository = NeteaseRepository(
        client: Dio()
          ..httpClientAdapter = _Adapter((request) {
            expect(request.method, 'GET');
            expect(request.uri.host, 'music.163.com');
            expect(request.uri.path, '/api/login/qrcode/unikey');
            expect(request.queryParameters, {'type': 3});
            expect(request.data, isNull);
            attempts++;
            if (attempts == 1) {
              throw DioException(
                requestOptions: request,
                type: DioExceptionType.connectionError,
              );
            }
            return _body(
              {'code': 200, 'unikey': 'fake-key'},
              headers: {
                'set-cookie': [
                  'NMTID=fake-tracking; Path=/; Secure',
                  'MUSIC_U=unconfirmed; Path=/; Secure',
                ],
              },
            );
          }),
        storage: _SessionStore(),
        retryDelay: (delay) async => delays.add(delay),
      );
      expect(await repository.qrKey(), 'fake-key');
      expect(attempts, 2);
      expect(delays, [const Duration(milliseconds: 250)]);
      expect(await repository.account(), isNull);
      expect(repository.playbackScope, 'guest');
    },
  );

  // QR requests stop at the GET retry limit; business rejections and invalid bodies are not retried.
  test('QR failures remain bounded and preserve business errors', () async {
    for (final kind in ['network', 'server', 'denied', 'empty']) {
      var attempts = 0;
      final repository = NeteaseRepository(
        client: Dio()
          ..httpClientAdapter = _Adapter((request) {
            attempts++;
            return switch (kind) {
              'network' => throw DioException(
                requestOptions: request,
                type: DioExceptionType.connectionError,
              ),
              'server' => _body({'code': 503}, status: 503),
              'denied' => _body({'code': 429}),
              _ => _body({'code': 200}),
            };
          }),
        storage: _SessionStore(),
        retryDelay: (_) async {},
      );
      await expectLater(repository.qrKey(), throwsA(isA<MusicFailure>()));
      expect(attempts, kind == 'network' || kind == 'server' ? 3 : 1);
    }
  });

  // Leaving a login during GET backoff must stop the next request instead of restarting an obsolete QR challenge.
  test('cancelled QR generation does not retry after backoff', () async {
    final waiting = Completer<void>();
    final release = Completer<void>();
    var attempts = 0;
    final repository = NeteaseRepository(
      client: Dio()
        ..httpClientAdapter = _Adapter((request) {
          attempts++;
          throw DioException(
            requestOptions: request,
            type: DioExceptionType.connectionError,
          );
        }),
      storage: _SessionStore(),
      retryDelay: (_) {
        waiting.complete();
        return release.future;
      },
    );
    final key = repository.qrKey();
    final rejected = expectLater(key, throwsA(isA<MusicFailure>()));
    await waiting.future;
    repository.cancelLogin();
    release.complete();
    await rejected;
    expect(attempts, 1);
  });

  // A superseded QR response cannot replace credentials or the newer login's tracking cookie.
  test(
    'a late QR key response is rejected after a newer login starts',
    () async {
      final pending = Completer<ResponseBody>();
      final started = Completer<void>();
      var attempts = 0;
      final storage = _SessionStore();
      final repository = _repository(
        storage,
        _Adapter((request) {
          attempts++;
          if (attempts == 1) {
            started.complete();
            return pending.future;
          }
          return _body(
            {'code': 200, 'unikey': 'new-key'},
            headers: {
              'set-cookie': ['NMTID=new-tracking; Path=/; Secure'],
            },
          );
        }),
      );
      final old = repository.qrKey();
      final rejected = expectLater(old, throwsA(isA<MusicFailure>()));
      await started.future;
      expect(await repository.qrKey(), 'new-key');
      pending.complete(
        _body(
          {'code': 200, 'unikey': 'old-key'},
          headers: {
            'set-cookie': [
              'NMTID=old-tracking; Path=/; Secure',
              'MUSIC_U=stale-user; Path=/; Secure',
            ],
          },
        ),
      );
      await rejected;
      expect(jsonDecode(storage.value!), {'NMTID': 'new-tracking'});
      expect(await repository.account(), isNull);
    },
  );

  // An opt-in live check verifies that the public GET challenge is accepted by the existing native poll endpoint without logging QR keys or cookies.
  test('LIVE QR GET challenge is compatible with EAPI polling', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final client = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 20),
        ),
      );
      addTearDown(() => client.close(force: true));
      final repository = NeteaseRepository(
        client: client,
        storage: _SessionStore(),
      );
      await repository.initialize();
      final key = await repository.qrKey();
      expect(key, isNotEmpty);
      expect(await repository.pollQr(key), 801);
      repository.cancelLogin();
    }, _LiveHttpOverrides());
  }, skip: Platform.environment['LIVE'] == null);

  // Each FM type sends Go's native mode and resolves ordered song IDs with privileges, excluding unavailable songs and programs.
  test('FM modes resolve full playable songs with ordered details', () async {
    SharedPreferences.setMockInitialValues({});
    final modes = <String>[];
    final repository = _repository(
      _SessionStore()..value = jsonEncode({'MUSIC_U': 'test-session'}),
      _Adapter((request) {
        expect(request.method, 'POST');
        final data = _eapiPayload(request);
        if (request.uri.path == '/eapi/v1/radio/get') {
          modes.add(data['mode'] as String);
          expect(data['limit'], 3);
          return _body({
            'code': 200,
            'data': [
              {'id': 11},
              {'id': 12},
              {'id': 13},
              {'id': 11},
              {'id': 14},
              {'id': 0},
            ],
          });
        }
        expect(request.uri.path, '/eapi/v3/song/detail');
        expect(jsonDecode(data['c'] as String), [
          {'id': 11},
          {'id': 12},
          {'id': 13},
          {'id': 14},
        ]);
        return _body({
          'code': 200,
          'songs': [
            {'id': 13, 'name': 'Free', 'fee': 0},
            {'id': 12, 'name': 'Unavailable'},
            {'id': 11, 'name': 'Allowed VIP', 'fee': 1},
            {'id': 14, 'name': 'Program', 'programId': 22},
          ],
          'privileges': [
            {'id': 11, 'st': 0, 'pl': 320000},
            {'id': 12, 'st': 0, 'pl': 0},
          ],
        });
      }),
    );
    await repository.initialize();
    for (final mode in RadioMode.values.where((mode) => mode.isFm)) {
      expect((await repository.personalFm(mode)).map((s) => s.id), [
        '11',
        '13',
      ]);
    }
    expect(modes, ['DEFAULT', 'FAMILIAR', 'EXPLORE']);
  });

  // Heart recommendations keep their seed/playlist cursor, decode songInfo and reject unavailable full tracks.
  test('heart mode sends its original seed and continuation cursor', () async {
    SharedPreferences.setMockInitialValues({});
    final repository = _repository(
      _SessionStore()..value = jsonEncode({'MUSIC_U': 'test-session'}),
      _Adapter((request) {
        expect(request.uri.path, '/eapi/playmode/intelligence/list');
        final data = _eapiPayload(request)
          ..remove('header')
          ..remove('e_r');
        expect(data, {
          'songId': '22',
          'startMusicId': '11',
          'playlistId': '99',
          'type': 'fromPlayOne',
          'count': 1,
        });
        return _body({
          'code': 200,
          'data': [
            {
              'songInfo': {
                'id': 33,
                'name': 'Heart',
                'fee': 1,
                'privilege': {'st': 0, 'pl': 320000},
              },
            },
            {
              'songInfo': {'id': 44, 'name': 'VIP', 'fee': 1},
            },
            {
              'songInfo': {
                'id': 55,
                'name': 'Removed',
                'privilege': {'st': -1, 'pl': 320000},
              },
            },
            {
              'songInfo': {'id': 33, 'name': 'Duplicate'},
            },
            {'songInfo': null},
          ],
        });
      }),
    );
    await repository.initialize();
    expect(
      (await repository.heartSongs(
        songId: '22',
        startSongId: '11',
        playlistId: '99',
      )).map((s) => s.id),
      ['33'],
    );
  });

  // Trash failures must surface once without retrying a write; guest FM must fail locally without a network request.
  test(
    'radio writes do not retry and guest access is rejected locally',
    () async {
      SharedPreferences.setMockInitialValues({});
      var requests = 0;
      final repository = _repository(
        _SessionStore()..value = jsonEncode({'MUSIC_U': 'test-session'}),
        _Adapter((request) {
          requests++;
          expect(request.uri.path, '/eapi/radio/trash/add');
          final data = _eapiPayload(request)
            ..remove('header')
            ..remove('e_r');
          expect(data, {'songId': '11', 'alg': 'RT', 'time': '25'});
          return _body({'code': 503}, status: 503);
        }),
      );
      await repository.initialize();
      await expectLater(repository.trashFm('11'), throwsA(isA<MusicFailure>()));
      expect(requests, 1);
      await repository.logout();
      await expectLater(
        repository.personalFm(RadioMode.recommended),
        throwsA(isA<MusicFailure>()),
      );
      expect(requests, 1);
    },
  );

  // Word lyrics use the desktop EAPI contract while retaining ordinary lyrics for fallback.
  test(
    'lyrics fetch LRC and real YRC using the separate encrypted endpoint',
    () async {
      final methods = <String>[];
      final repository = _repository(
        _SessionStore(),
        _Adapter((request) {
          methods.add(request.method);
          if (request.method == 'GET') {
            expect(request.queryParameters['id'], '12');
            return _body({
              'code': 200,
              'lrc': {'lyric': '[00:01.00]普通'},
            });
          }
          expect(request.uri.path, '/eapi/song/lyric/v1');
          final payload = _eapiPayload(request)
            ..remove('header')
            ..remove('e_r');
          expect(payload, {
            'id': '12',
            'cp': false,
            'tv': 0,
            'lv': 0,
            'rv': 0,
            'kv': 0,
            'yv': 0,
            'ytv': 0,
            'yrv': 0,
          });
          return _body({
            'code': 200,
            'yrc': {'lyric': '[1000,500](1000,500,0)逐字'},
          });
        }),
      );
      final lyrics = await repository.lyrics('12');
      expect(methods, ['GET', 'POST']);
      expect(lyrics.lrc, '[00:01.00]普通');
      expect(
        parseLyrics(lyrics.lrc, yrc: lyrics.yrc).single.words.single.text,
        '逐字',
      );
    },
  );

  // A rejected optional YRC request must leave LRC usable and must not retry the POST.
  test('YRC failure falls back without retrying a POST', () async {
    var posts = 0;
    final repository = _repository(
      _SessionStore(),
      _Adapter((request) {
        if (request.method == 'GET') {
          return _body({
            'code': 200,
            'lrc': {'lyric': '[00:01.00]普通'},
          });
        }
        posts++;
        return _body({'code': 503}, status: 503);
      }),
    );
    final lyrics = await repository.lyrics('12');
    expect(posts, 1);
    expect(lyrics.yrc, isEmpty);
    expect(parseLyrics(lyrics.lrc, yrc: lyrics.yrc).single.text, '普通');
  });

  // Logging out during YRC must reject the whole stale response, including its LRC fallback.
  test('lyrics reject an old session after logout during YRC', () async {
    final pending = Completer<ResponseBody>();
    final started = Completer<void>();
    final repository = _repository(
      _SessionStore(),
      _Adapter((request) {
        if (request.method == 'GET') {
          return _body({
            'code': 200,
            'lrc': {'lyric': '[00:01.00]old'},
          });
        }
        started.complete();
        return pending.future;
      }),
    );
    final rejected = expectLater(
      repository.lyrics('12'),
      throwsA(isA<MusicFailure>()),
    );
    await started.future;
    await repository.logout();
    pending.complete(
      _body({
        'code': 200,
        'yrc': {'lyric': '[1000,500](1000,500,0)old'},
      }),
    );
    await rejected;
  });

  // Chart summaries preserve server ordering, playlist identity and preview titles while filtering invalid or duplicate boards.
  test(
    'charts decode the Go toplist contract without song-detail fanout',
    () async {
      var requests = 0;
      final repository = _repository(
        _SessionStore(),
        _Adapter((request) {
          requests++;
          expect(request.method, 'GET');
          expect(request.uri.path, '/api/toplist/detail');
          return _body({
            'code': 200,
            'list': [
              {
                'id': 100,
                'name': '榜单一',
                'coverImgUrl': 'http://art.example/chart.jpg',
                'updateFrequency': '每天更新',
                'trackCount': 100,
                'tracks': [
                  {'first': '歌曲甲', 'second': '歌手甲'},
                  {'first': '歌曲乙'},
                  {'first': '歌曲丙', 'second': '歌手丙'},
                  {'first': '第四首'},
                ],
              },
              {'id': 101, 'name': '榜单二'},
              {'id': 100, 'name': '重复'},
              {'id': 0, 'name': '无效'},
            ],
          });
        }),
      );
      final charts = await repository.charts();
      expect(requests, 1);
      expect(charts.map((c) => c.playlist.id), ['100', '101']);
      expect(charts.first.playlist.artwork?.scheme, 'https');
      expect(charts.first.playlist.updateFrequency, '每天更新');
      expect(charts.first.playlist.count, 100);
      expect(charts.first.preview.map((s) => s.name), ['歌曲甲', '歌曲乙', '歌曲丙']);
      expect(charts.first.preview.first.artist, '歌手甲');
      expect(charts.first.preview[1].artist, isEmpty);
      expect(charts.last.preview, isEmpty);
    },
  );

  // Each search category sends the matching API type and decodes only that category, including legacy fields and raw paging rows.
  test('search categories decode the matching catalog records', () async {
    final types = <int>[];
    final repository = _repository(
      _SessionStore(),
      _Adapter((request) {
        expect(request.method, 'GET');
        expect(request.uri.path, '/api/cloudsearch/pc');
        expect(request.queryParameters['s'], '山');
        expect(request.queryParameters['offset'], 30);
        expect(request.queryParameters['limit'], 30);
        types.add(request.queryParameters['type'] as int);
        return _body({
          'code': 200,
          'result': {
            'songs': [
              {
                'id': 1,
                'name': '歌曲',
                'artists': [
                  {'id': 11, 'name': '歌手'},
                ],
                'album': {'id': 21, 'name': '专辑'},
              },
              {'id': 0},
            ],
            'songCount': 100,
            'artists': [
              {
                'id': 11,
                'name': '歌手',
                'img1v1Url': 'http://art.example/artist.jpg',
              },
            ],
            'artistCount': 40,
            'albums': [
              {
                'id': 21,
                'name': '专辑',
                'artist': {'id': 11, 'name': '歌手'},
                'picUrl': 'http://art.example/album.jpg',
              },
            ],
            'albumCount': 50,
            'playlists': [
              {
                'id': 31,
                'name': '歌单',
                'coverImgUrl': 'http://art.example/playlist.jpg',
                'trackCount': 12,
                'creator': {'userId': 41, 'nickname': '听众'},
              },
            ],
            'playlistCount': 60,
            'userprofiles': [
              {
                'userId': 41,
                'nickname': '听众',
                'avatarUrl': 'http://art.example/user.jpg',
              },
            ],
            'userprofileCount': 70,
            'djRadios': [
              {'id': 99, 'name': 'ignored'},
            ],
            'djRadiosCount': 999,
          },
        });
      }),
    );
    final songs = await repository.search(' 山 ', offset: 30);
    expect(songs.songs.single.albumId, '21');
    expect(songs.songs.single.artists.single.id, '11');
    expect(songs.total, 100);
    expect(songs.consumedCount, 2);
    final artists = await repository.search(
      '山',
      category: SearchCategory.artists,
      offset: 30,
    );
    expect(artists.artists.single.id, '11');
    expect(artists.artists.single.artwork?.scheme, 'https');
    expect(artists.total, 40);
    expect(artists.songs, isEmpty);
    final albums = await repository.search(
      '山',
      category: SearchCategory.albums,
      offset: 30,
    );
    expect(albums.albums.single.artist, '歌手');
    expect(albums.total, 50);
    final playlists = await repository.search(
      '山',
      category: SearchCategory.playlists,
      offset: 30,
    );
    expect(playlists.playlists.single.count, 12);
    expect(playlists.playlists.single.creatorId, '41');
    expect(playlists.total, 60);
    final users = await repository.search(
      '山',
      category: SearchCategory.users,
      offset: 30,
    );
    expect(users.users.single.id, '41');
    expect(users.users.single.artwork?.scheme, 'https');
    expect(users.total, 70);
    expect(types, [1, 100, 10, 1000, 1002]);
  });

  // GET requests retry transient transport failures, while the final response is decoded normally.
  test('GET retries transient failures', () async {
    var attempts = 0;
    final repository = NeteaseRepository(
      client: Dio()
        ..httpClientAdapter = _Adapter((request) {
          if (request.method == 'POST') return _body({'code': 200});
          attempts++;
          if (attempts < 3) {
            throw DioException(
              requestOptions: request,
              type: DioExceptionType.connectionError,
            );
          }
          return _body({
            'code': 200,
            'lrc': {'lyric': '[00:00.00]ok'},
          });
        }),
      storage: _SessionStore(),
      retryDelay: (_) async {},
    );

    expect((await repository.lyrics('1')).lrc, '[00:00.00]ok');
    expect(attempts, 3);
  });

  // GET retries a temporary server response, then returns the first successful payload.
  test('GET retries temporary HTTP failures', () async {
    var attempts = 0;
    final repository = NeteaseRepository(
      client: Dio()
        ..httpClientAdapter = _Adapter((request) {
          if (request.method == 'POST') return _body({'code': 200});
          attempts++;
          return attempts == 1
              ? _body({'code': 503}, status: 503)
              : _body({
                  'code': 200,
                  'lrc': {'lyric': 'ok'},
                });
        }),
      storage: _SessionStore(),
      retryDelay: (_) async {},
    );

    expect((await repository.lyrics('1')).lrc, 'ok');
    expect(attempts, 2);
  });

  // Song comments decode the thread response and preserve hot/latest sections for the UI.
  test('song comments use the song thread and decode comment fields', () async {
    final repository = NeteaseRepository(
      client: Dio()
        ..httpClientAdapter = _Adapter((request) {
          expect(request.method, 'GET');
          expect(request.uri.path, '/api/v1/resource/comments/R_SO_4_12');
          expect(request.queryParameters, {'offset': 0, 'limit': 20});
          return _body({
            'code': 200,
            'total': 2,
            'more': false,
            'hotComments': [
              {
                'commentId': 99,
                'content': '好听',
                'time': 1700000000000,
                'likedCount': 8,
                'user': {
                  'nickname': '听歌的人',
                  'avatarUrl': 'http://art.example/a.jpg',
                },
                'ipLocation': {'location': '四川'},
                'showFloorComment': {'replyCount': 3},
              },
            ],
            'comments': [
              {
                'commentId': 100,
                'content': '循环播放',
                'time': 1700000000000,
                'user': {'nickname': '另一位听众'},
              },
            ],
          });
        }),
      storage: _SessionStore(),
      retryDelay: (_) async {},
    );

    final page = await repository.comments('12');
    expect(page.total, 2);
    expect(page.hot.single.id, '99');
    expect(page.hot.single.user.avatar?.scheme, 'https');
    expect(page.hot.single.replyCount, 3);
    expect(page.comments.single.content, '循环播放');
  });

  // Floor replies use the parent comment and song thread identifiers and decode returned replies.
  test('comment replies request the floor endpoint', () async {
    final repository = NeteaseRepository(
      client: Dio()
        ..httpClientAdapter = _Adapter((request) {
          expect(request.method, 'POST');
          expect(request.uri.path, '/weapi/resource/comment/floor/get');
          expect(
            (request.data as Map).keys,
            containsAll(['params', 'encSecKey']),
          );
          return _body({
            'code': 200,
            'data': {
              'comments': [
                {
                  'commentId': 101,
                  'content': '回复内容',
                  'time': 1700000000000,
                  'user': {'nickname': '回复用户'},
                },
              ],
            },
          });
        }),
      storage: _SessionStore(),
      retryDelay: (_) async {},
    );

    final replies = await repository.commentReplies('12', '100');
    expect(replies.single.id, '101');
    expect(replies.single.content, '回复内容');
  });

  // Comment likes use the EAPI like and unlike endpoints without retrying writes.
  test('comment like and unlike send the expected EAPI paths', () async {
    final paths = <String>[];
    final repository = NeteaseRepository(
      client: Dio()
        ..httpClientAdapter = _Adapter((request) {
          paths.add(request.uri.path);
          expect(request.method, 'POST');
          expect((request.data as Map).keys, contains('params'));
          return _body({'code': 200});
        }),
      storage: _SessionStore(),
      retryDelay: (_) async {},
    );

    await repository.likeComment('12', '100', true);
    await repository.likeComment('12', '100', false);
    expect(paths, ['/eapi/v1/comment/like', '/eapi/v1/comment/unlike']);
  });

  // Publishing and replying use the encrypted web API form and preserve the operation payload contract.
  test('publish and reply comments use the web API endpoints', () async {
    final paths = <String>[];
    final repository = NeteaseRepository(
      client: Dio()
        ..httpClientAdapter = _Adapter((request) {
          paths.add(request.uri.path);
          expect(request.method, 'POST');
          expect(
            (request.data as Map).keys,
            containsAll(['params', 'encSecKey']),
          );
          return _body({'code': 200});
        }),
      storage: _SessionStore(),
      retryDelay: (_) async {},
    );

    await repository.publishComment('12', '新评论');
    await repository.replyComment('12', '100', '回复内容');
    expect(paths, [
      '/weapi/resource/comments/add',
      '/weapi/v1/resource/comments/reply',
    ]);
  });

  // POST requests must not be retried after a transport failure because writes may be duplicated.
  test('POST does not retry transient failures', () async {
    var attempts = 0;
    final repository = NeteaseRepository(
      client: Dio()
        ..httpClientAdapter = _Adapter((request) {
          attempts++;
          throw DioException(
            requestOptions: request,
            type: DioExceptionType.connectionError,
          );
        }),
      storage: _SessionStore(),
      retryDelay: (_) async {},
    );

    await expectLater(
      repository.sendSmsCode('13800138000'),
      throwsA(isA<MusicFailure>()),
    );
    expect(attempts, 1);
  });

  // SMS login validates input, sends the site forms, and persists the returned user session.
  test('SMS login requests a code and stores the returned session', () async {
    final requests = <RequestOptions>[];
    var login = false;
    final storage = _SessionStore();
    final repository = _repository(
      storage,
      _Adapter((request) {
        requests.add(request);
        if (request.uri.path == '/weapi/sms/captcha/sent') {
          expect(request.method, 'POST');
          expect(
            (request.data as Map).keys,
            containsAll(['params', 'encSecKey']),
          );
          return _body({'code': 200});
        }
        expect(request.uri.path, '/weapi/w/login/cellphone');
        expect(
          (request.data as Map).keys,
          containsAll(['params', 'encSecKey']),
        );
        login = true;
        return _body(
          {'code': 200},
          headers: {
            'set-cookie': ['MUSIC_U=sms-user; Path=/; Secure'],
          },
        );
      }),
    );
    await repository.sendSmsCode(' 13800138000 ');
    await repository.loginWithSms('13800138000', '123456');
    expect(login, isTrue);
    expect(requests.map((request) => request.uri.path), [
      '/weapi/sms/captcha/sent',
      '/weapi/w/login/cellphone',
    ]);
    expect(storage.value, contains('"MUSIC_U":"sms-user"'));
    expect(repository.playbackScope, isNot('guest'));
  });

  // Invalid SMS login fields must fail before touching the network.
  test('SMS login rejects malformed phone and code locally', () async {
    var requests = 0;
    final repository = _repository(
      _SessionStore(),
      _Adapter((_) {
        requests++;
        return _body({'code': 200});
      }),
    );
    await expectLater(
      repository.sendSmsCode('abc'),
      throwsA(isA<MusicFailure>()),
    );
    await expectLater(
      repository.loginWithSms('13800138000', '12'),
      throwsA(isA<MusicFailure>()),
    );
    expect(requests, 0);
  });

  // SMS login must parse a JSON success body even when the endpoint uses HTTP 401 for its response.
  test('SMS login accepts a JSON success response with HTTP 401', () async {
    final repository = _repository(
      _SessionStore(),
      _Adapter((request) {
        expect(request.uri.path, '/weapi/w/login/cellphone');
        return _body(
          {'code': 200},
          status: 401,
          headers: {
            'set-cookie': ['MUSIC_U=sms-user; Path=/; Secure'],
          },
        );
      }),
    );
    await repository.loginWithSms('13800138000', '123456');
    expect(repository.playbackScope, isNot('guest'));
  });

  // User playlist paging must retain ownership/subscription markers and merge duplicate page boundaries without losing later playlists.
  test('personal playlists decode grouping fields across pages', () async {
    final offsets = <int>[];
    final repository = _repository(
      _SessionStore(),
      _Adapter((request) {
        expect(request.uri.path, '/api/user/playlist');
        final offset = request.queryParameters['offset'] as int;
        offsets.add(offset);
        return _body({
          'code': 200,
          'more': offset == 0,
          'playlist': [
            {
              'id': 1,
              'name': 'Created',
              'creator': {'userId': 42, 'nickname': 'Listener'},
            },
            if (offset == 0)
              {
                'id': 2,
                'name': 'Likes',
                'specialType': 5,
                'creator': {'userId': 42},
              }
            else
              {
                'id': 3,
                'name': 'Saved',
                'subscribed': true,
                'creator': {'userId': 99},
              },
          ],
        });
      }),
    );
    final result = await repository.userPlaylists('42');
    expect(offsets, [0, 200]);
    expect(result.map((p) => p.id), ['1', '2', '3']);
    expect(result[0].creatorId, '42');
    expect(result[1].isLikedSongs, isTrue);
    expect(result[2].subscribed, isTrue);
    expect(result[2].creatorId, '99');
  });

  // Playlist pages preserve the tracks order and only fetch detail for IDs missing from tracks.
  test(
    'playlist pages follow tracks and append missing IDs in order',
    () async {
      final ids = [for (var id = 102; id >= 2; id--) id];
      final repository = _repository(
        _SessionStore(),
        _Adapter((request) {
          if (request.uri.path == '/api/v6/playlist/detail') {
            return _body({
              'playlist': {
                'id': 42,
                'trackCount': 99,
                'tracks': [
                  for (final id in ids) {'id': id, 'name': 'Track $id'},
                ],
                'trackIds': [
                  {'id': 1},
                  for (final id in ids.reversed) {'id': id},
                  {'id': 103},
                ],
              },
            });
          }
          expect(request.uri.path, '/eapi/v3/song/detail');
          expect(_eapiPayload(request)['c'], '[{"id":1},{"id":103}]');
          return _body({
            'songs': [
              {'id': 103, 'name': 'Last'},
              {'id': 1, 'name': 'First extra'},
            ],
          });
        }),
      );
      final first = await repository.playlist('42');
      final second = await repository.playlist('42', offset: 100);
      final pastEnd = await repository.playlist('42', offset: 200);
      expect(first.total, 103);
      expect(second.total, 103);
      expect(
        first.songs.map((song) => song.id),
        ids.take(100).map((id) => '$id'),
      );
      expect(second.songs.map((song) => song.id), ['2', '1', '103']);
      expect(second.songs.first.name, 'Track 2');
      expect(pastEnd.songs, isEmpty);
    },
  );

  // The NetEase liked library uses the owned playlist's WEAPI tracks in order across the first and subsequent pages.
  test('liked library keeps the owned playlist WEAPI order', () async {
    final session = _SessionStore()
      ..value = jsonEncode({'MUSIC_U': 'fake-session', '__csrf': 'fake-csrf'});
    final ids = [for (var id = 101; id > 0; id--) id];
    var detailRequests = 0;
    var writes = 0;
    final repository = _repository(
      session,
      _Adapter((request) {
        if (request.uri.path == '/api/user/playlist') {
          expect(request.queryParameters['uid'], '42');
          return _body({
            'playlist': [
              {
                'id': 7,
                'specialType': 5,
                'subscribed': true,
                'creator': {'userId': 43},
              },
              {
                'id': 8,
                'specialType': 5,
                'creator': {'userId': 42},
              },
            ],
          });
        }
        if (request.uri.path == '/eapi/radio/like') {
          expect(_eapiPayload(request)['trackId'], '102');
          writes++;
          return _body({'code': 200});
        }
        if (request.uri.path == '/eapi/v3/song/detail') {
          expect(_eapiPayload(request)['c'], '[{"id":102}]');
          return _body({
            'songs': [
              {'id': 102, 'name': 'New favorite'},
            ],
          });
        }
        expect(request.uri.path, '/weapi/v6/playlist/detail');
        expect(request.method, 'POST');
        expect(request.queryParameters['csrf_token'], 'fake-csrf');
        expect(request.data, contains('encSecKey'));
        detailRequests++;
        return _body({
          'playlist': {
            'id': 8,
            'specialType': 5,
            'trackCount': 99,
            'tracks': [
              for (final id in ids) {'id': id, 'name': 'Track $id'},
            ],
            'trackIds': [
              for (final id in ids.reversed) {'id': id},
            ],
          },
        });
      }),
    );
    await repository.initialize();
    final container = ProviderContainer(
      overrides: [
        libraryRepositoryProvider.overrideWithValue(repository),
        accountProvider.overrideWith(
          (_) async => const Profile('42', 'Listener', null),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(likedLibraryProvider, (_, _) {});
    final first = await container.read(likedLibraryProvider.future);
    expect(first.total, ids.length);
    expect(first.hasMore, isTrue);
    expect(
      first.songs.map((song) => song.id),
      ids.take(100).map((id) => '$id'),
    );
    await container.read(likedLibraryProvider.notifier).loadMore();
    final all = container.read(likedLibraryProvider).requireValue;
    expect(all.songs.map((song) => song.id), ids.map((id) => '$id'));
    expect(all.songs.last.name, 'Track 1');
    expect(all.hasMore, isFalse);
    await container.read(likedSongsProvider.notifier).toggle('102');
    final updated = await container.read(likedLibraryProvider.future);
    expect(updated.songs.map((song) => song.id), [
      '102',
      ...ids.take(99).map((id) => '$id'),
    ]);
    expect(writes, 1);
    expect(detailRequests, 1);
  });

  // A subscribed liked playlist cannot stand in for the account's own favorites.
  test('liked songs stay empty when no owned liked playlist exists', () async {
    final repository = _repository(
      _SessionStore()..value = jsonEncode({'MUSIC_U': 'fake-session'}),
      _Adapter((request) {
        expect(request.uri.path, '/api/user/playlist');
        return _body({
          'playlist': [
            {'id': 7, 'specialType': 5, 'subscribed': true},
          ],
        });
      }),
    );
    await repository.initialize();
    expect(await repository.likedSongIds('42'), isEmpty);
  });

  // 查找本人喜欢的歌单命中后应立即停止翻页，不再请求后续歌单分页。
  test(
    'liked playlist lookup stops paging once the owned playlist is found',
    () async {
      var playlistPages = 0;
      final repository = _repository(
        _SessionStore()
          ..value = jsonEncode({
            'MUSIC_U': 'fake-session',
            '__csrf': 'fake-csrf',
          }),
        _Adapter((request) {
          if (request.uri.path == '/api/user/playlist') {
            playlistPages++;
            expect(request.queryParameters['offset'], 0);
            return _body({
              'more': true,
              'playlist': [
                {
                  'id': 8,
                  'specialType': 5,
                  'subscribed': false,
                  'creator': {'userId': 42},
                },
              ],
            });
          }
          expect(request.uri.path, '/weapi/v6/playlist/detail');
          return _body({
            'playlist': {
              'id': 8,
              'tracks': [
                {'id': 11, 'name': 'Song 11'},
              ],
              'trackIds': [
                {'id': 11},
              ],
            },
          });
        }),
      );
      await repository.initialize();
      final liked = await repository.likedPlaylistSongs('42');
      expect(playlistPages, 1);
      expect(liked.ids, {'11'});
      expect(liked.songs['11']?.name, 'Song 11');
    },
  );

  // 歌单 tracks 与 trackIds 中的重复曲目 ID 应去重且保持首次出现的顺序。
  test(
    'playlist tracks deduplicate duplicate IDs across tracks and trackIds',
    () async {
      final repository = _repository(
        _SessionStore(),
        _Adapter((request) {
          if (request.uri.path == '/api/v6/playlist/detail') {
            return _body({
              'playlist': {
                'id': 42,
                'tracks': [
                  {'id': 10, 'name': 'First 10'},
                  {'id': 10, 'name': 'Duplicate 10'},
                ],
                'trackIds': [
                  {'id': 10},
                  {'id': 20},
                  {'id': 20},
                  {'id': 30},
                ],
              },
            });
          }
          expect(request.uri.path, '/eapi/v3/song/detail');
          expect(_eapiPayload(request)['c'], '[{"id":20},{"id":30}]');
          return _body({
            'songs': [
              {'id': 20, 'name': 'Track 20'},
              {'id': 30, 'name': 'Track 30'},
            ],
          });
        }),
      );
      final page = await repository.playlist('42');
      expect(page.total, 3);
      expect(page.songs.map((song) => song.id), ['10', '20', '30']);
      expect(page.songs.first.name, 'First 10');
    },
  );

  // Batched song metadata must preserve requested order and duplicate identities, omit unavailable rows, and avoid network calls for invalid/empty batches.
  test(
    'song details preserve input order despite unordered and missing API rows',
    () async {
      var requests = 0;
      final repository = _repository(
        _SessionStore(),
        _Adapter((request) {
          requests++;
          expect(request.uri.path, '/eapi/v3/song/detail');
          expect(request.method, 'POST');
          return _body({
            'code': 200,
            'songs': [
              {'id': 2, 'name': 'Two'},
              {'id': 1, 'name': 'One'},
            ],
          });
        }),
      );
      expect(
        (await repository.songDetails(['1', '3', '2', '1'])).map((s) => s.id),
        ['1', '2', '1'],
      );
      expect(await repository.songDetails([]), isEmpty);
      await expectLater(
        repository.songDetails(['invalid']),
        throwsA(isA<MusicFailure>()),
      );
      await expectLater(
        repository.songDetails(List.filled(101, '1')),
        throwsA(isA<MusicFailure>()),
      );
      expect(requests, 1);
    },
  );

  // Authenticated startup keeps the same recovery scope, while login/logout must invalidate the previous session's queue.
  test(
    'playback scope survives startup and changes only with user credentials',
    () async {
      SharedPreferences.setMockInitialValues({});
      final storage = _SessionStore()
        ..value = jsonEncode({'MUSIC_U': 'fake-old-user', 'NMTID': 'tracking'});
      var cookie = 'NMTID=new-tracking; Path=/; Secure';
      final repository = _repository(
        storage,
        _Adapter(
          (_) => _body(
            {'code': 803},
            headers: {
              'set-cookie': [cookie],
            },
          ),
        ),
      );
      await repository.initialize();
      final original = repository.playbackScope;
      expect(original, isNot('guest'));
      expect(original, isNot(contains('fake-old-user')));
      final scopes = <String>[];
      repository.onPlaybackScopeChanged = scopes.add;
      await repository.pollQr('test-key');
      expect(repository.playbackScope, original);
      expect(scopes, isEmpty);
      cookie = 'MUSIC_U=fake-new-user; Path=/; Secure';
      await repository.pollQr('test-key');
      expect(repository.playbackScope, isNot(original));
      expect(scopes, [repository.playbackScope]);
      final restarted = _repository(
        storage,
        _Adapter((_) => _body({'code': 200})),
      );
      await restarted.initialize();
      expect(restarted.playbackScope, repository.playbackScope);
      await repository.logout();
      expect(repository.playbackScope, 'guest');
      expect(scopes.last, 'guest');
    },
  );

  // The chosen bitrate or level must reach the server while its actual downgrade stays visible.
  test(
    'quality choices use the web session and preserve actual stream levels',
    () async {
      final queries = <RequestOptions>[];
      final repository = _repository(
        _SessionStore(),
        _Adapter((request) {
          queries.add(request);
          return _body({
            'code': 200,
            'data': [
              {
                'code': 200,
                'url': 'http://audio.example/music.mp3',
                'level': 'exhigh',
                'type': 'mp3',
                'br': 320000,
              },
            ],
          });
        }),
      );
      for (final quality in AudioQuality.values) {
        final source = await repository.stream('42', quality: quality);
        final request = queries.last;
        expect(request.method, 'GET');
        expect(request.uri.host, 'music.163.com');
        expect(request.queryParameters['ids'], '[42]');
        if (quality.bitrate != null) {
          expect(request.uri.path, '/api/song/enhance/player/url');
          expect(request.queryParameters['br'], quality.bitrate);
        } else {
          expect(request.uri.path, '/api/song/enhance/player/url/v1');
          expect(request.queryParameters['level'], quality.level);
          expect(
            request.queryParameters['encodeType'],
            quality == AudioQuality.vivid ? 'mp3' : 'flac',
          );
          if (quality == AudioQuality.sky) {
            expect(request.queryParameters['immerseType'], 'ste');
          }
        }
        expect(source.quality, 'exhigh');
        expect(source.format, 'mp3');
        expect(source.uri.scheme, 'https');
      }
    },
  );

  // Compressed bitrate alone cannot prove lossless, Hi-Res or spatial quality.
  test('unreported FLAC quality remains unknown', () async {
    final repository = _repository(
      _SessionStore(),
      _Adapter(
        (_) => _body({
          'code': 200,
          'data': [
            {
              'url': 'https://audio.example/music.flac',
              'type': 'flac',
              'br': 1800000,
            },
          ],
        }),
      ),
    );
    expect(
      (await repository.stream('42', quality: AudioQuality.hires)).quality,
      'unknown',
    );
  });

  // An unavailable advanced endpoint must not lock out the working MP3 fallback.
  test('v1 cooldown prevents repeated probes while compatible playback remains available', () async {
    var count = 0;
    final repository = _repository(
      _SessionStore(),
      _Adapter((request) {
        count++;
        return request.uri.path.endsWith('/v1')
            ? _body({'code': -460})
            : _body({
                'code': 200,
                'data': [
                  {'url': 'https://audio.example/full.mp3', 'br': 320000},
                ],
              });
      }),
    );
    await expectLater(
      repository.stream('42', quality: AudioQuality.lossless),
      throwsA(isA<MusicFailure>()),
    );
    await expectLater(
      repository.stream('42', quality: AudioQuality.hires),
      throwsA(isA<MusicFailure>()),
    );
    expect(count, 1);
    expect((await repository.stream('42')).quality, 'exhigh');
    expect(count, 2);
  });

  // A trial flag in an advanced response is not permission to play the complete track.
  test(
    'advanced trials and row-level failures never expose a playable URL',
    () async {
      for (final row in [
        {
          'url': 'https://audio.example/trial.flac',
          'freeTrialInfo': {'end': 30},
        },
        {'url': 'https://audio.example/denied.flac', 'code': 404},
        {'url': null, 'code': 200},
      ]) {
        final repository = _repository(
          _SessionStore(),
          _Adapter(
            (_) => _body({
              'code': 200,
              'data': [row],
            }),
          ),
        );
        await expectLater(
          repository.stream('42', quality: AudioQuality.lossless),
          throwsA(isA<MusicFailure>()),
        );
      }
    },
  );
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  // Native EAPI authentication must match Go's cookie whitelist and form escaping.
  test(
    'native EAPI excludes guest credentials from signed-in requests',
    () async {
      final repository = _repository(
        _SessionStore()
          ..value = jsonEncode({
            'MUSIC_U': 'fake-user-cookie',
            'MUSIC_A': 'fake-guest-cookie',
            '__csrf': 'fake csrf',
          }),
        _Adapter((request) {
          expect(request.method, 'POST');
          expect(request.headers.containsKey('Referer'), isFalse);
          final cookie = request.headers['Cookie'] as String;
          expect(cookie, contains('MUSIC_U=fake-user-cookie'));
          expect(cookie, contains('__csrf=fake+csrf'));
          expect(cookie, isNot(contains('MUSIC_A=')));
          return _body({
            'code': 200,
            'songs': [
              {'id': 1},
            ],
          });
        }),
      );
      await repository.initialize();
      expect((await repository.songDetails(['1'])).single.id, '1');
    },
  );

  // Ordinary API responses rotate cookies too; keeping only QR cookies left later playback stale.
  test(
    'updated session cookies are carried into the next EAPI request',
    () async {
      final storage = _SessionStore()
        ..value = jsonEncode({
          'MUSIC_U': 'fake-user-cookie',
          'NMTID': 'old-token',
        });
      final repository = _repository(
        storage,
        _Adapter((request) {
          if (request.uri.path == '/api/song/lyric') {
            return _body(
              {
                'code': 200,
                'lrc': {'lyric': ''},
              },
              headers: {
                'set-cookie': [
                  'NMTID=fresh-token; Path=/; Secure',
                  'unrelated=ignored; Path=/',
                ],
              },
            );
          }
          expect(request.headers['Cookie'], contains('NMTID=fresh-token'));
          expect(
            request.headers['Cookie'],
            contains('MUSIC_U=fake-user-cookie'),
          );
          return _body({
            'code': 200,
            'data': [
              {'url': 'https://audio.example/full.mp3'},
            ],
          });
        }),
      );
      await repository.initialize();
      await repository.lyrics('1');
      await repository.stream('2');
      expect(jsonDecode(storage.value!), {
        'MUSIC_U': 'fake-user-cookie',
        'NMTID': 'fresh-token',
      });
    },
  );

  // A -460 during switching must pause requests, not hammer the API for every next-song click.
  test(
    'playback restrictions keep their code and enforce a bounded cooldown',
    () async {
      var now = DateTime.utc(2026, 11, 9);
      var requests = 0;
      final repository = NeteaseRepository(
        storage: _SessionStore()
          ..value = jsonEncode({
            'MUSIC_U': 'fake-user-cookie',
            'MUSIC_A': 'fake-guest-cookie',
            '__csrf': 'fake csrf',
          }),
        now: () => now,
        client: Dio()
          ..httpClientAdapter = _Adapter((request) {
            requests++;
            expect(request.uri.path, '/api/song/enhance/player/url');
            expect(request.method, 'GET');
            expect(request.queryParameters['br'], 320000);
            final cookie = request.headers['Cookie'] as String;
            expect(cookie, contains('MUSIC_U=fake-user-cookie'));
            return _body(
              requests == 1
                  ? {'code': -460}
                  : {
                      'code': 200,
                      'data': [
                        {'url': 'https://audio.example/full.mp3', 'br': 320000},
                      ],
                    },
            );
          }),
      );
      final restricted = isA<MusicFailure>().having(
        (e) => e.code,
        'service code',
        -460,
      );
      await repository.initialize();
      await expectLater(repository.stream('1'), throwsA(restricted));
      await expectLater(repository.stream('2'), throwsA(restricted));
      expect(requests, 1);
      now = now.add(const Duration(seconds: 30));
      expect((await repository.stream('2')).quality, 'exhigh');
      expect(requests, 2);
    },
  );

  // Discovery used to repeat generic playlists instead of Go's account feed.
  test(
    'signed-in discovery uses the Go home endpoints and preserves order',
    () async {
      final paths = <String>[];
      final repository = _repository(
        _SessionStore(),
        _Adapter((request) {
          paths.add(request.uri.path);
          switch (request.uri.path) {
            case '/api/v3/discovery/recommend/songs':
              return _body({
                'code': 200,
                'data': {
                  'dailySongs': [
                    {
                      'id': 32,
                      'name': 'Second',
                      'ar': [
                        {'name': 'Artist'},
                      ],
                      'al': {},
                    },
                    {'id': 11, 'name': 'First', 'ar': [], 'al': {}},
                  ],
                },
              });
            case '/api/v1/discovery/recommend/resource':
              return _body({
                'code': 200,
                'recommend': [
                  {
                    'id': 9,
                    'name': 'Radar',
                    'picUrl': 'http://art.example/radar.jpg',
                    'playcount': 254400000,
                  },
                  {'id': 4, 'name': 'Personal'},
                ],
              });
            case '/api/toplist/detail':
              return _body({
                'code': 200,
                'list': [
                  {'id': 7, 'name': 'Chart', 'updateFrequency': '每天更新'},
                ],
              });
            case '/api/personalized/playlist':
              expect(request.queryParameters['limit'], 30);
              return _body({
                'code': 200,
                'result': [
                  {'id': 5, 'name': 'Featured'},
                ],
              });
            default:
              throw StateError('Unexpected endpoint');
          }
        }),
      );
      final feed = await repository.discover(personalized: true);
      expect(paths.toSet(), {
        '/api/v3/discovery/recommend/songs',
        '/api/v1/discovery/recommend/resource',
        '/api/toplist/detail',
        '/api/personalized/playlist',
      });
      expect(feed.dailySongs.map((s) => s.id), ['32', '11']);
      expect(feed.recommendedPlaylists.map((p) => p.id), ['9', '4']);
      expect(feed.recommendedPlaylists.first.playCount, 254400000);
      expect(feed.recommendedPlaylists.first.artwork?.scheme, 'https');
      expect(feed.charts.single.id, '7');
      expect(feed.charts.single.updateFrequency, '每天更新');
      expect(feed.featuredPlaylists.single.id, '5');
      expect(feed.errors, isEmpty);
    },
  );

  // A failed public section must not hide other results or request private picks for a guest.
  test('guest discovery preserves other sections when charts fail', () async {
    final paths = <String>[];
    final repository = _repository(
      _SessionStore(),
      _Adapter((request) {
        paths.add(request.uri.path);
        return _body(switch (request.uri.path) {
          '/api/v3/discovery/recommend/songs' => {
            'code': 200,
            'data': {'dailySongs': []},
          },
          '/api/toplist/detail' => {'code': 500},
          '/api/personalized/playlist' => {
            'code': 200,
            'result': [
              {'id': 2, 'name': 'Guest'},
            ],
          },
          _ => throw StateError('Unexpected endpoint'),
        });
      }),
    );
    await repository.initialize();
    final feed = await repository.discover();
    expect(paths, isNot(contains('/api/v1/discovery/recommend/resource')));
    expect(feed.personalized, isFalse);
    expect(feed.featuredPlaylists.single.id, '2');
    expect(feed.errors.keys, [DiscoverSection.charts]);
  });

  // Logout must invalidate the complete feed even if its individual failures are recoverable.
  test('discovery cannot return private results after logout', () async {
    final response = Completer<ResponseBody>();
    final repository = _repository(
      _SessionStore(),
      _Adapter((_) => response.future),
    );
    final pending = repository.discover(personalized: true);
    final rejected = expectLater(pending, throwsA(isA<MusicFailure>()));
    await repository.logout();
    response.complete(
      _body({
        'code': 200,
        'result': [],
        'recommend': [],
        'list': [],
        'data': {'dailySongs': []},
      }),
    );
    await rejected;
  });

  // Cancelling a dismissed login invalidates its late successful response.
  test('cancelled QR login never persists a late session', () async {
    final response = Completer<ResponseBody>();
    final storage = _SessionStore();
    final repository = _repository(storage, _Adapter((_) => response.future));
    await repository.initialize();
    final poll = repository.pollQr('test-key');
    final rejected = expectLater(poll, throwsA(isA<MusicFailure>()));
    repository.cancelLogin();
    response.complete(
      _body(
        {'code': 803},
        headers: {
          'set-cookie': ['MUSIC_U=fake-test-cookie; Path=/; Secure'],
        },
      ),
    );
    await rejected;
    expect(storage.value, isNull);
    expect(await repository.account(), isNull);
  });

  // Logout must win even when a keychain write from login is still in progress.
  test('logout deletes credentials after an in-flight login write', () async {
    final storage = _SessionStore()..blockedWrite = Completer<void>();
    final repository = _repository(
      storage,
      _Adapter(
        (_) => _body(
          {'code': 803},
          headers: {
            'set-cookie': ['MUSIC_U=fake-test-cookie; Path=/; Secure'],
          },
        ),
      ),
    );
    await repository.initialize();
    final poll = repository.pollQr('test-key');
    final rejected = expectLater(poll, throwsA(isA<MusicFailure>()));
    await storage.writeStarted.future;
    final logout = repository.logout();
    storage.blockedWrite!.complete();
    await Future.wait([rejected, logout]);
    expect(storage.value, isNull);
    expect(await repository.account(), isNull);
  });

  // Invalid stored JSON is removed rather than preventing guest startup.
  test('a non-map stored session recovers as guest', () async {
    final storage = _SessionStore()..value = '[]';
    final repository = _repository(
      storage,
      _Adapter((_) => _body({'code': 200})),
    );
    await repository.initialize();
    expect(storage.value, isNull);
    expect(await repository.account(), isNull);
  });

  // Pagination keeps playlists beyond the first page without duplicate IDs.
  test(
    'personal playlists include subsequent pages in service order',
    () async {
      final offsets = <int>[];
      final repository = _repository(
        _SessionStore(),
        _Adapter((request) {
          final offset = request.queryParameters['offset'] as int;
          offsets.add(offset);
          return _body({
            'code': 200,
            'more': offset == 0,
            'playlist': [
              {'id': offset == 0 ? 1 : 2, 'name': 'Playlist', 'trackCount': 3},
            ],
          });
        }),
      );
      final rows = await repository.userPlaylists('test-user');
      expect(rows.map((row) => row.id), ['1', '2']);
      expect(offsets, [0, 200]);
    },
  );

  // Trial URLs must not be exposed as full playable tracks.
  test(
    'trial-only stream responses produce a recoverable rights error',
    () async {
      final repository = _repository(
        _SessionStore(),
        _Adapter(
          (_) => _body({
            'code': 200,
            'data': [
              {
                'url': 'https://audio.example/trial.mp3',
                'freeTrialInfo': {'end': 30},
              },
            ],
          }),
        ),
      );
      await expectLater(repository.stream('1'), throwsA(isA<MusicFailure>()));
    },
  );

  // 并发请求遇到 301 时应单飞刷新网易云 token、重试原请求，且不改变 playbackScope 或泄漏内部元数据到 Cookie。
  test('NetEase 301 triggers singleflight token refresh without changing playbackScope or leaking metadata', () async {
    final now = DateTime.utc(2026, 11, 10, 12);
    final storage = _SessionStore()
      ..value = jsonEncode({'MUSIC_U': 'old-music-u', '__csrf': 'old-csrf'});
    var refreshCalls = 0;
    var scopeChanges = 0;
    final refreshStarted = Completer<void>();
    final refreshGate = Completer<void>();
    final repository = NeteaseRepository(
      storage: storage,
      now: () => now,
      client: Dio()
        ..httpClientAdapter = _Adapter((request) async {
          final cookie = request.headers['Cookie'] as String? ?? '';
          expect(cookie, isNot(contains('_scopeSeed')));
          expect(cookie, isNot(contains('_refreshedAt')));
          if (request.uri.path == '/eapi/login/token/refresh') {
            refreshCalls++;
            if (!refreshStarted.isCompleted) refreshStarted.complete();
            await refreshGate.future;
            return _body(
              {'code': 200},
              headers: {
                'set-cookie': [
                  'MUSIC_U=rotated-music-u; Path=/; HttpOnly',
                  '__csrf=rotated-csrf; Path=/',
                ],
              },
            );
          }
          if (cookie.contains('MUSIC_U=old-music-u')) {
            return _body({'code': 301});
          }
          expect(cookie, contains('MUSIC_U=rotated-music-u'));
          return _body({
            'code': 200,
            'songs': [
              {'id': 101},
              {'id': 202},
            ],
          });
        }),
    )..onPlaybackScopeChanged = (_) => scopeChanges++;
    await repository.initialize();
    final beforeScope = repository.playbackScope;
    final first = repository.songDetails(['101', '202']);
    final second = repository.songDetails(['101', '202']);
    await refreshStarted.future;
    refreshGate.complete();
    final results = await Future.wait([first, second]);
    expect(results[0].map((song) => song.id), ['101', '202']);
    expect(results[1].map((song) => song.id), ['101', '202']);
    expect(refreshCalls, 1);
    expect(repository.playbackScope, beforeScope);
    expect(scopeChanges, 0);
    final saved = jsonDecode(storage.value!) as Map<String, dynamic>;
    expect(saved['MUSIC_U'], 'rotated-music-u');
    expect(saved['_scopeSeed'], 'old-music-u');
    expect(saved['_refreshedAt'], now.millisecondsSinceEpoch);
  });

  // 超过 24 小时的网易云会话在 account() 前应尝试主动刷新，且刷新失败时静默降级不阻断正常读取。
  test('NetEase account proactively refreshes after 24h and ignores unsupported refresh failure', () async {
    final oldTime = DateTime.utc(2026, 11, 8, 0).millisecondsSinceEpoch;
    final now = DateTime.utc(2026, 11, 10, 0);
    var refreshShouldFail = false;
    var refreshCalls = 0;

    Future<Profile?> runCase() async {
      final storage = _SessionStore()
        ..value = jsonEncode({
          'MUSIC_U': 'existing-music-u',
          '_refreshedAt': oldTime,
        });
      final repository = NeteaseRepository(
        storage: storage,
        now: () => now,
        client: Dio()
          ..httpClientAdapter = _Adapter((request) {
            if (request.uri.path == '/eapi/login/token/refresh') {
              refreshCalls++;
              if (refreshShouldFail) return _body({'code': 301});
              return _body(
                {'code': 200},
                headers: {
                  'set-cookie': ['MUSIC_U=fresh-music-u; Path=/'],
                },
              );
            }
            return _body({
              'code': 200,
              'profile': {'userId': 7, 'nickname': '网易用户'},
            });
          }),
      );
      await repository.initialize();
      final profile = await repository.account();
      final saved = jsonDecode(storage.value!) as Map<String, dynamic>;
      if (!refreshShouldFail) {
        expect(saved['MUSIC_U'], 'fresh-music-u');
        expect(saved['_refreshedAt'], now.millisecondsSinceEpoch);
      } else {
        expect(saved['MUSIC_U'], 'existing-music-u');
      }
      return profile;
    }

    expect((await runCase())?.name, '网易用户');
    refreshShouldFail = true;
    expect((await runCase())?.name, '网易用户');
    expect(refreshCalls, 2);
  });

  // 网易云刷新进行中如果退出登录，延迟返回的刷新响应不得恢复已清空的会话。
  test('NetEase logout during in-flight token refresh discards late refresh result', () async {
    final storage = _SessionStore()
      ..value = jsonEncode({'MUSIC_U': 'old-music-u'});
    final refreshStarted = Completer<void>();
    final refreshGate = Completer<void>();
    final repository = NeteaseRepository(
      storage: storage,
      client: Dio()
        ..httpClientAdapter = _Adapter((request) async {
          if (request.uri.path == '/eapi/login/token/refresh') {
            if (!refreshStarted.isCompleted) refreshStarted.complete();
            await refreshGate.future;
            return _body(
              {'code': 200},
              headers: {
                'set-cookie': ['MUSIC_U=late-music-u; Path=/'],
              },
            );
          }
          return _body({'code': 301});
        }),
    );
    await repository.initialize();
    final call = repository.songDetails(['101', '202']);
    final failed = expectLater(call, throwsA(isA<MusicFailure>()));
    await refreshStarted.future;
    await repository.logout();
    refreshGate.complete();
    await failed;
    expect(storage.value, isNull);
    expect(await repository.account(), isNull);
  });
}
