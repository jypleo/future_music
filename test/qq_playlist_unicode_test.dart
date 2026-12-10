import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/core/models/music.dart';

import 'qq_test_support.dart';

String legacyTitle(String title) =>
    String.fromCharCodes(title.runes.map((rune) => rune & 0xffff));

void main() {
  // QQ's legacy list truncates emoji to low 16-bit code points; use the canonical title while preserving list metadata and order.
  test('QQ created and saved playlist titles retain full Unicode', () async {
    const names = ['🎧 合辑 🍋🥥', '豈与普通歌单', '纯音乐', '💿 收藏'];
    final headers = <String>[];
    final http = QqHttpFake()
      ..respond = (request) {
        if (request.method == 'GET') {
          if (request.uri.path.contains('fcg_user_created_diss')) {
            return QqHttpFake.json({
              'code': 0,
              'data': {
                'disslist': [
                  for (var i = 0; i < 3; i++)
                    {
                      'tid': 900 + i,
                      'dirid': 10 + i,
                      'diss_name': legacyTitle(names[i]),
                      'song_cnt': 32,
                      'diss_cover': 'https://example.com/cover.jpg',
                    },
                ],
              },
            });
          }
          return QqHttpFake.json({
            'code': 0,
            'data': {
              'cdlist': [
                {'dissid': 903, 'dissname': legacyTitle(names[3])},
              ],
            },
          });
        }
        final param = QqHttpFake.request(request)['param'] as Map;
        final id = '${param['disstid']}';
        headers.add(id);
        return QqHttpFake.result(request, {
          'dirinfo': {'title': names[int.parse(id) - 900]},
        });
      };
    final repo = http.repository(store: QqMemorySession(signedIn: true));
    await repo.initialize();
    final playlists = await repo.userPlaylists('qq:12345');
    expect(playlists.map((p) => p.name), names);
    expect(playlists.map((p) => p.id), [
      'qq:900',
      'qq:901',
      'qq:902',
      'qq:903',
    ]);
    expect(playlists.first.count, 32);
    expect(playlists.first.artwork?.host, 'example.com');
    expect(playlists.first.creatorId, 'qq:12345');
    expect(playlists.first.subscribed, isFalse);
    expect(playlists.last.subscribed, isTrue);
    expect(headers, unorderedEquals(['900', '901', '903']));
  });

  // A failed optional canonical-name read must not hide the music library, but logout still invalidates an in-flight result.
  test('QQ Unicode recovery tolerates failures and fences logout', () async {
    final pending = Completer<void>();
    final entered = Completer<void>();
    var wait = false;
    final http = QqHttpFake()
      ..respond = (request) async {
        if (request.method == 'GET') {
          return QqHttpFake.json({
            'code': 0,
            'data': {
              'disslist': [
                {'tid': 900, 'dirid': 10, 'diss_name': legacyTitle('🎧')},
              ],
            },
          });
        }
        if (wait) {
          entered.complete();
          await pending.future;
        }
        return QqHttpFake.result(request, {}, code: 500);
      };
    final repo = http.repository(store: QqMemorySession(signedIn: true));
    await repo.initialize();
    expect(
      (await repo.userPlaylists('qq:12345')).single.name,
      legacyTitle('🎧'),
    );
    wait = true;
    final loading = repo.userPlaylists('qq:12345');
    final rejected = expectLater(loading, throwsA(isA<MusicFailure>()));
    await entered.future;
    await repo.logout();
    pending.complete();
    await rejected;
  });
}
