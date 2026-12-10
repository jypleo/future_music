import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/core/models/audio_quality.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/network/qq_protocol.dart';
import 'package:mygo_music_mobile/core/network/qq_repository.dart';

import 'qq_test_support.dart';

class _LiveHttp extends HttpOverrides {}

void main() {
  // A fixed upstream signing vector catches digest/index/encoding mistakes before sending signed QQ requests.
  test('QQ request signing matches the upstream SHA-1 vector', () {
    expect(
      qqSign('{"comm":{"ct":11}}'),
      'zzc59fd0a5v8pablerq2e9axkocuvf4gymq5s0e895b63',
    );
  });

  // Song identities and links must survive older/nested QQ DTOs without being mistaken for NetEase IDs.
  test('QQ songs preserve stable platform IDs, mids and metadata', () {
    final song = decodeQqSong({'songInfo': qqTrack})!;
    expect(song.id, 'qq:42');
    expect(song.albumId, 'qq:album-mid');
    expect(song.artists.single.id, 'qq:singer-mid');
    expect(song.duration, const Duration(minutes: 4));
    expect(decodeQqSong({'mid': 'incomplete'}), isNull);
    final encrypted = 'encrypted/uin+=';
    expect(qqRaw(qqId(encrypted)), encrypted);
    expect(() => qqRaw('42'), throwsA(isA<MusicFailure>()));
  });

  for (final category in SearchCategory.values) {
    // Each category must send QQ's own search_type/page fields and decode its distinct DTO.
    test('QQ search maps $category and advances pages', () async {
      final (type, group, row) = switch (category) {
        SearchCategory.songs => (0, 'song', qqTrack),
        SearchCategory.artists => (
          1,
          'singer',
          {'singerMID': 'singer-mid', 'singerName': 'Singer'},
        ),
        SearchCategory.albums => (
          2,
          'album',
          {
            'albumMID': 'album-mid',
            'albumName': 'Album',
            'singerName': 'Singer',
          },
        ),
        SearchCategory.playlists => (
          3,
          'songlist',
          {'dissid': '900', 'dissname': 'List', 'song_count': 30},
        ),
        SearchCategory.users => (
          8,
          'user',
          {
            'encrypt_uin': 'euin/key',
            'title': 'Listener',
            'pic': 'https://y.gtimg.cn/avatar.jpg',
          },
        ),
      };
      final http = QqHttpFake()
        ..respond = (r) {
          final request = QqHttpFake.request(r);
          expect(request['method'], 'DoSearchForQQMusicDesktop');
          expect(qmap(request['param'])['search_type'], type);
          expect(qmap(request['param'])['page_num'], 2);
          expect(qmap(request['param'])['num_per_page'], 30);
          expect(r.uri.host, 'u6.y.qq.com');
          return QqHttpFake.result(r, {
            'body': {
              group: {
                'list': [row],
              },
            },
            'meta': {'sum': 61, 'nextpage': 3},
          });
        };
      final repo = http.repository(store: QqMemorySession(signedIn: true));
      await repo.initialize();
      final page = await repo.search('sample', category: category, offset: 30);
      expect(page.length, 1);
      expect(page.total, 61);
      expect(page.consumedCount, 1);
      final id = switch (category) {
        SearchCategory.songs => page.songs.single.id,
        SearchCategory.artists => page.artists.single.id,
        SearchCategory.albums => page.albums.single.id,
        SearchCategory.playlists => page.playlists.single.id,
        SearchCategory.users => page.users.single.id,
      };
      expect(id, startsWith('qq:'));
    });
  }

  // Guest search uses the public CGI; the desktop song search requires a QQ session.
  test('QQ guest search uses JSONP CGI and counts raw rows', () async {
    final http = QqHttpFake()
      ..respond = (r) {
        expect(r.method, 'GET');
        expect(r.uri.path, '/soso/fcgi-bin/client_search_cp');
        expect(r.queryParameters['p'], 2);
        return ResponseBody.fromString(
          'callback(${jsonEncode({
            'code': 0,
            'data': {
              'song': {
                'list': [
                  qqTrack,
                  {'mid': 'incomplete'},
                ],
                'totalnum': 80,
              },
            },
          })});',
          200,
        );
      };
    final page = await http.repository().search('sample', offset: 30);
    expect(page.songs.single.id, 'qq:42');
    expect(page.total, 80);
    expect(page.consumedCount, 2);
  });

  // Restored queues only retain numeric IDs, so streaming must resolve track info before building the quality filename.
  test(
    'QQ playback resolves persisted IDs and requests real quality filenames',
    () async {
      final http = QqHttpFake()
        ..respond = (r) {
          final req = QqHttpFake.request(r);
          if (req['method'] == 'CgiGetTrackInfo') {
            expect(qmap(req['param'])['ids'], [42]);
            return QqHttpFake.result(r, {
              'tracks': [qqTrack],
            });
          }
          expect(qmap(req['param'])['filename'], [
            'F000media-midmedia-mid.flac',
          ]);
          expect(qmap(req['param'])['songmid'], ['song-mid']);
          return QqHttpFake.result(r, {
            'midurlinfo': [
              {'purl': 'F000media-mid.flac?vkey=fake'},
            ],
            'sip': ['http://audio.example/', 'https://audio.example/'],
          });
        };
      final source = await http.repository().stream(
        'qq:42',
        quality: AudioQuality.lossless,
      );
      expect(source.quality, 'lossless');
      expect(source.format, 'flac');
      expect(source.uri.scheme, 'https');
      expect(http.requests, hasLength(2));
      expect(
        http.requests.every((r) => !r.headers.containsKey('Cookie')),
        isTrue,
      );
    },
  );

  for (final (quality, filename) in [
    (AudioQuality.standard, 'M500media-midmedia-mid.mp3'),
    (AudioQuality.higher, 'C600media-midmedia-mid.m4a'),
    (AudioQuality.exhigh, 'M800media-midmedia-mid.mp3'),
    (AudioQuality.lossless, 'F000media-midmedia-mid.flac'),
    (AudioQuality.hires, 'RS01media-midmedia-mid.flac'),
  ]) {
    // QQ filenames repeat media_mid twice; omitting the second copy caused empty grants even for otherwise playable songs.
    test('QQ stream encodes the $quality media filename', () async {
      final http = QqHttpFake()
        ..respond = (r) {
          final req = QqHttpFake.request(r);
          if (req['method'] == 'CgiGetTrackInfo') {
            return QqHttpFake.result(r, {
              'tracks': [qqTrack],
            });
          }
          expect(qmap(req['param'])['filename'], [filename]);
          return QqHttpFake.result(r, {
            'midurlinfo': [
              {'purl': filename},
            ],
            'sip': ['https://audio.example/'],
          });
        };
      final source = await http.repository().stream('qq:42', quality: quality);
      expect(source.quality, quality.level);
    });
  }

  for (final item in [
    <String, dynamic>{'purl': ''},
    {'purl': 'file.flac', 'ekey': 'encrypted'},
    {'purl': 'preview.mp3', 'is_trial': 1},
  ]) {
    // Missing grants, encrypted resources and previews must never be accepted as complete ordinary audio.
    test(
      'QQ stream rejects unavailable media ${item.keys.join('-')}',
      () async {
        final http = QqHttpFake()
          ..respond = (r) =>
              QqHttpFake.request(r)['method'] == 'CgiGetTrackInfo'
              ? QqHttpFake.result(r, {
                  'tracks': [qqTrack],
                })
              : QqHttpFake.result(r, {
                  'midurlinfo': [item],
                });
        await expectLater(
          http.repository().stream('qq:42'),
          throwsA(isA<MusicFailure>()),
        );
      },
    );
  }

  // Transient GET errors may retry, but QQ's POST reads and writes must still issue only one HTTP submission.
  test('QQ retries GET alone and never replays a POST', () async {
    var gets = 0;
    final http = QqHttpFake()
      ..respond = (r) {
        if (r.method == 'GET' && gets++ > 0) {
          return ResponseBody.fromBytes(
            [137, 80, 78, 71],
            200,
            headers: {
              'set-cookie': ['qrsig=synthetic; Path=/'],
            },
          );
        }
        throw DioException(
          requestOptions: r,
          type: DioExceptionType.connectionError,
        );
      };
    final repo = http.repository();
    final qr = await repo.createLoginQr();
    expect(qr.image, isNotEmpty);
    expect(gets, 2);
    await expectLater(
      repo.search('sample', category: SearchCategory.artists),
      throwsA(isA<MusicFailure>()),
    );
    expect(http.requests.where((r) => r.method == 'POST'), hasLength(1));
  });

  // A cancelled challenge must not poll or overwrite either platform's stored credentials.
  test('QQ QR waiting states and cancellation stay challenge scoped', () async {
    var code = '66';
    final store = QqMemorySession();
    final http = QqHttpFake()
      ..respond = (r) {
        if (r.uri.path.endsWith('ptqrshow')) {
          return ResponseBody.fromBytes(
            [137, 80, 78, 71],
            200,
            headers: {
              'set-cookie': ['qrsig=synthetic; Path=/'],
            },
          );
        }
        return ResponseBody.fromString(
          "ptuiCB('$code','0','','0','waiting','nick')",
          200,
        );
      };
    final repo = http.repository(store: store);
    final qr = await repo.createLoginQr();
    expect(await repo.pollLoginQr(qr.key), 801);
    code = '67';
    expect(await repo.pollLoginQr(qr.key), 802);
    code = '65';
    expect(await repo.pollLoginQr(qr.key), 800);
    repo.cancelLogin();
    final count = http.requests.length;
    await expectLater(repo.pollLoginQr(qr.key), throwsA(isA<MusicFailure>()));
    expect(http.requests.length, count);
    expect(store.value, isNull);
  });

  // Cancelling while OAuth is pending must stop before exchanging the authorization code or persisting a session.
  test('QQ cancels an in-flight OAuth exchange', () async {
    final authorized = Completer<ResponseBody>(), reached = Completer<void>();
    final store = QqMemorySession();
    final http = QqHttpFake()
      ..respond = (r) {
        if (r.uri.path.endsWith('ptqrshow')) {
          return ResponseBody.fromBytes(
            [137, 80, 78, 71],
            200,
            headers: {
              'set-cookie': ['qrsig=synthetic; Path=/'],
            },
          );
        }
        if (r.uri.path.endsWith('ptqrlogin')) {
          return ResponseBody.fromString(
            "ptuiCB('0','0','https://ssl.ptlogin2.qq.com/check_sig?uin=12345&ptsigx=fake','0','ok','nick')",
            200,
          );
        }
        if (r.uri.path.endsWith('check_sig')) {
          return ResponseBody.fromString(
            '',
            302,
            headers: {
              'set-cookie': ['p_skey=synthetic-oauth-key; Domain=graph.qq.com'],
            },
          );
        }
        reached.complete();
        return authorized.future;
      };
    final repo = http.repository(store: store);
    final qr = await repo.createLoginQr();
    final poll = repo.pollLoginQr(qr.key);
    final rejected = expectLater(poll, throwsA(isA<MusicFailure>()));
    await reached.future;
    repo.cancelLogin();
    authorized.complete(
      ResponseBody.fromString(
        '',
        302,
        headers: {
          'location': ['https://y.qq.com/portal/wx_redirect.html?code=fake'],
        },
      ),
    );
    await rejected;
    expect(store.value, isNull);
    expect(http.requests.any((r) => r.uri.host == 'u.y.qq.com'), isFalse);
  });

  // Only a confirmed OAuth exchange may save a QQ session and change the playback scope.
  test('QQ login exchanges OAuth once and stores its own session', () async {
    final store = QqMemorySession();
    final http = QqHttpFake()
      ..respond = (r) {
        if (r.uri.path.endsWith('ptqrshow')) {
          return ResponseBody.fromBytes(
            [137, 80, 78, 71],
            200,
            headers: {
              'set-cookie': ['qrsig=synthetic; Path=/'],
            },
          );
        }
        if (r.uri.path.endsWith('ptqrlogin')) {
          return ResponseBody.fromString(
            "ptuiCB('0','0','https://ssl.ptlogin2.qq.com/check_sig?uin=12345&ptsigx=fake','0','ok','nick')",
            200,
          );
        }
        if (r.uri.path.endsWith('check_sig')) {
          return ResponseBody.fromString(
            '',
            302,
            headers: {
              'set-cookie': ['p_skey=synthetic-oauth-key; Domain=graph.qq.com'],
            },
          );
        }
        if (r.uri.path.endsWith('authorize')) {
          return ResponseBody.fromString(
            '',
            302,
            headers: {
              'location': [
                'https://y.qq.com/portal/wx_redirect.html?code=fake',
              ],
            },
          );
        }
        expect(QqHttpFake.request(r)['method'], 'QQLogin');
        return QqHttpFake.result(r, {
          'musicid': '12345',
          'musickey': 'synthetic-new-key',
        });
      };
    final repo = http.repository(store: store);
    var changed = false;
    repo.onPlaybackScopeChanged = (_) => changed = true;
    final qr = await repo.createLoginQr();
    expect(await repo.pollLoginQr(qr.key), 803);
    expect(changed, isTrue);
    expect(qmap(jsonDecode(store.value!))['uin'], '12345');
    expect(store.writes, 1);
    expect(repo.playbackScope, startsWith('qq:'));
    expect(repo.playbackScope, isNot(contains('synthetic')));
  });

  // Liking must use QQ's account directory (201), numeric song ID and Android credential context exactly once.
  test(
    'QQ likes use the account directory and validate write results',
    () async {
      final store = QqMemorySession(signedIn: true);
      final http = QqHttpFake()
        ..respond = (r) {
          if (r.method == 'GET') {
            return QqHttpFake.json({
              'code': 0,
              'data': r.uri.path.contains('created_diss')
                  ? {
                      'disslist': [
                        {'tid': 900, 'dirid': 201, 'diss_name': 'Likes'},
                      ],
                    }
                  : {'cdlist': []},
            });
          }
          final req = QqHttpFake.request(r);
          expect(req['method'], 'AddSonglist');
          expect(qmap(req['param'])['v_songInfo'], [
            {'songId': 42, 'songType': 0},
          ]);
          expect(qmap(req['param'])['dirId'], 201);
          expect(QqHttpFake.body(r)['comm']['ct'], 11);
          expect(QqHttpFake.body(r)['comm']['cv'], 14090008);
          expect(r.uri.path, '/cgi-bin/musicu.fcg');
          return QqHttpFake.result(r, {'retCode': 0});
        };
      final repo = http.repository(store: store);
      await repo.initialize();
      await repo.setSongLiked('qq:42', true);
      expect(http.requests.where((r) => r.method == 'POST'), hasLength(1));
    },
  );

  // Reply expansion and comment pagination must pass QQ cursors rather than using NetEase comment parameters.
  test('QQ comments keep the next-page cursor and decode replies', () async {
    final http = QqHttpFake()
      ..respond = (r) {
        final req = QqHttpFake.request(r),
            param = qmap(QqHttpFake.request(r)['param']);
        if (req['method'] == 'GetReplyCommentList') {
          expect(param['RootCmId'], 'root');
          return QqHttpFake.result(r, {
            'CommentList': {
              'Comments': [
                {
                  'CmId': 'reply',
                  'Nick': 'R',
                  'Content': 'reply',
                  'PubTime': 100,
                },
              ],
            },
          });
        }
        expect(param['BizId'], '42');
        expect(
          param['LastCommentSeqNo'],
          param['PageNum'] == 0 ? '' : 'cursor-1',
        );
        return QqHttpFake.result(r, {
          'CommentList': {
            'Comments': [
              {
                'CmId': 'root',
                'SeqNo': 'cursor-1',
                'Nick': 'N',
                'Content': 'text',
                'PubTime': 100,
                'ReplyCnt': 1,
              },
            ],
            'Total': 2,
            'HasMore': 1,
          },
          'CommentList2': {'Comments': []},
        });
      };
    final repo = http.repository();
    expect(
      (await repo.comments('qq:42', limit: 1)).comments.single.replyCount,
      1,
    );
    await repo.comments('qq:42', offset: 1, limit: 1);
    expect((await repo.commentReplies('qq:42', 'root')).single.id, 'reply');
  });

  // 并发请求遇到 QQ 票据过期码时应单飞刷新并重试一次，同时保持同账号 playbackScope 不变。
  test('QQ expired business code triggers singleflight refresh and preserves playbackScope', () async {
    final store = QqMemorySession(
      initial: {
        'uin': '12345',
        'musickey': 'old-key',
        'refresh_key': 'old-refresh-key',
        'refresh_idx': '1',
        'loginType': 2,
        'scopeKey': 'old-key',
      },
    );
    var now = DateTime.utc(2026, 11, 10, 12);
    var refreshCalls = 0;
    var scopeChanges = 0;
    final refreshGate = Completer<void>();
    final firstRefreshSeen = Completer<void>();
    final http = QqHttpFake()
      ..respond = (r) async {
        final req = QqHttpFake.request(r);
        final comm = qmap(QqHttpFake.body(r)['comm']);
        if (req['module'] == 'music.login.LoginServer' &&
            req['method'] == 'Login') {
          refreshCalls++;
          if (!firstRefreshSeen.isCompleted) firstRefreshSeen.complete();
          await refreshGate.future;
          final param = qmap(req['param']);
          expect(param['refresh_key'], 'old-refresh-key');
          expect(param['refresh_idx'], '1');
          expect(param['musickey'], 'old-key');
          expect(param['musicid'], 12345);
          expect(comm['tmeLoginType'], '2');
          return QqHttpFake.result(r, {
            'musickey': 'new-key',
            'refresh_key': 'new-refresh-key',
            'refresh_idx': '2',
            'musickeyCreateTime': now.millisecondsSinceEpoch ~/ 1000,
            'expired_in': 259200,
          });
        }
        if (comm['authst'] == 'old-key') {
          return QqHttpFake.result(r, {}, code: 1000);
        }
        expect(comm['authst'], 'new-key');
        return QqHttpFake.result(r, {
          'body': {
            'song': {
              'list': [qqTrack],
            },
          },
        });
      };
    final repo = http.repository(store: store, now: () => now)
      ..onPlaybackScopeChanged = (_) => scopeChanges++;
    await repo.initialize();
    final beforeScope = repo.playbackScope;
    final first = repo.search('周杰伦');
    final second = repo.search('林俊杰');
    await firstRefreshSeen.future;
    refreshGate.complete();
    final results = await Future.wait([first, second]);
    expect(results[0].songs, hasLength(1));
    expect(results[1].songs, hasLength(1));
    expect(refreshCalls, 1);
    expect(repo.playbackScope, beforeScope);
    expect(scopeChanges, 0);
    final saved = qmap(jsonDecode(store.value!));
    expect(saved['musickey'], 'new-key');
    expect(saved['refresh_key'], 'new-refresh-key');
    expect(saved['refresh_idx'], '2');
    expect(saved['scopeKey'], 'old-key');
  });

  // 临近过期的 QQ 会话在读取账号信息前应主动刷新票据，避免等待接口报错才续期。
  test(
    'QQ account proactively refreshes near expiry using injected clock',
    () async {
      final createdAt =
          DateTime.utc(2026, 11, 10, 0).millisecondsSinceEpoch ~/ 1000;
      final now = DateTime.utc(2026, 11, 10, 13);
      final store = QqMemorySession(
        initial: {
          'uin': '12345',
          'musickey': 'old-key',
          'refresh_key': 'old-refresh-key',
          'refresh_idx': '1',
          'musickeyCreateTime': createdAt,
          'expired_in': 86400,
          'loginType': 2,
          'scopeKey': 'old-key',
        },
      );
      var refreshCalls = 0;
      final http = QqHttpFake()
        ..respond = (r) {
          if (r.method == 'GET') {
            expect(r.headers['Cookie'], contains('qm_keyst=proactive-key'));
            return QqHttpFake.json({
              'code': 0,
              'data': {
                'creator': {
                  'nick': 'QQ用户',
                  'headpic': 'https://img.example/a.jpg',
                },
              },
            });
          }
          final req = QqHttpFake.request(r);
          expect(req['module'], 'music.login.LoginServer');
          expect(req['method'], 'Login');
          refreshCalls++;
          return QqHttpFake.result(r, {
            'musickey': 'proactive-key',
            'refresh_key': 'proactive-refresh',
            'refresh_idx': '2',
            'musickeyCreateTime': now.millisecondsSinceEpoch ~/ 1000,
            'expired_in': 86400,
          });
        };
      final repo = http.repository(store: store, now: () => now);
      await repo.initialize();
      final profile = await repo.account();
      expect(refreshCalls, 1);
      expect(profile?.name, 'QQ用户');
      expect(qmap(jsonDecode(store.value!))['musickey'], 'proactive-key');
    },
  );

  // 刷新请求进行中如果用户退出登录，延迟到达的刷新结果必须被丢弃，不能写回已清空会话。
  test(
    'QQ logout during in-flight refresh discards late refresh credentials',
    () async {
      final store = QqMemorySession(
        initial: {
          'uin': '12345',
          'musickey': 'old-key',
          'refresh_key': 'old-refresh-key',
          'loginType': 2,
        },
      );
      final refreshStarted = Completer<void>();
      final refreshGate = Completer<void>();
      final http = QqHttpFake()
        ..respond = (r) async {
          final req = QqHttpFake.request(r);
          if (req['module'] == 'music.login.LoginServer' &&
              req['method'] == 'Login') {
            if (!refreshStarted.isCompleted) refreshStarted.complete();
            await refreshGate.future;
            return QqHttpFake.result(r, {
              'musickey': 'late-key',
              'refresh_key': 'late-refresh',
            });
          }
          return QqHttpFake.result(r, {}, code: 1000);
        };
      final repo = http.repository(store: store);
      await repo.initialize();
      final search = repo.search('周杰伦');
      final failed = expectLater(search, throwsA(isA<MusicFailure>()));
      await refreshStarted.future;
      await repo.logout();
      refreshGate.complete();
      await failed;
      expect(store.value, isNull);
      expect(await repo.account(), isNull);
    },
  );

  // Read-only public API smoke test is opt-in and emits no account, challenge or signed media URLs.
  test('LIVE QQ public search charts and QR challenge', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final repo = QqRepository(storage: QqMemorySession());
      final songs = await repo.search('周杰伦');
      expect(songs.songs, isNotEmpty);
      final charts = await repo.charts();
      expect(charts, isNotEmpty);
      final chart = await repo.playlist(charts.first.playlist.id);
      expect(chart.songs, isNotEmpty);
      final feed = await repo.discover();
      expect(feed.recommendedPlaylists, isNotEmpty);
      final playlist = await repo.playlist(feed.recommendedPlaylists.first.id);
      expect(playlist.songs, isNotEmpty);
      final song = songs.songs.first;
      expect(await repo.songDetails([song.id]), isNotEmpty);
      expect((await repo.lyrics(song.id)).lrc, isNotEmpty);
      await repo.comments(song.id);
      final qr = await repo.createLoginQr();
      expect(qr.image, isNotEmpty);
      expect(await repo.pollLoginQr(qr.key), 801);
      repo.cancelLogin();
    }, _LiveHttp());
  }, skip: Platform.environment['LIVE'] != '1');
}
