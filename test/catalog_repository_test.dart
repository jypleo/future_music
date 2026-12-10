import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/network/netease_repository.dart';
import 'package:mygo_music_mobile/core/storage/session_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Store implements SessionStore {
  @override
  Future<String?> read() async =>
      jsonEncode({'MUSIC_U': 'fake-catalog-session'});
  @override
  Future<void> write(String value) async {}
  @override
  Future<void> clear() async {}
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);
  final FutureOr<Map<String, dynamic>> Function(RequestOptions) respond;
  @override
  Future<ResponseBody> fetch(
    RequestOptions request,
    Stream<Uint8List>? data,
    Future<void>? cancel,
  ) async => ResponseBody.fromString(
    jsonEncode(await respond(request)),
    200,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );
  @override
  void close({bool force = false}) {}
}

Future<NeteaseRepository> repository(
  FutureOr<Map<String, dynamic>> Function(RequestOptions) respond,
) async {
  SharedPreferences.setMockInitialValues({});
  final r = NeteaseRepository(
    client: Dio()..httpClientAdapter = _Adapter(respond),
    storage: _Store(),
  );
  await r.initialize();
  return r;
}

void main() {
  // Both song API shapes must retain real artist and album IDs without manufacturing a navigable ID for name-only credits.
  test('song links decode both legacy and current API shapes', () {
    for (final legacy in [false, true]) {
      final song = decodeSong({
        'id': 1,
        'name': 'Song',
        legacy ? 'artists' : 'ar': [
          {'id': 11, 'name': 'First'},
          {'id': 12, 'name': 'Second'},
          {'id': 0, 'name': 'Credit only'},
        ],
        legacy ? 'album' : 'al': {'id': 21, 'name': 'Album'},
      });
      expect(song.artists.map((a) => a.id), ['11', '12']);
      expect(song.albumId, '21');
      expect(song.artist, 'First / Second / Credit only');
    }
  });
  // Detail reads must validate identities, preserve track order and supply missing track links from the album profile.
  test(
    'artist and album details preserve identity and fill missing links',
    () async {
      final r = await repository((request) {
        if (request.uri.path == '/api/v1/artist/11') {
          return {
            'code': 200,
            'artist': {
              'id': 11,
              'name': 'Artist',
              'trans': 'Translated',
              'alias': ['Translated', 'Other'],
              'followed': true,
            },
            'hotSongs': [
              {'id': 2},
              {'id': 1},
            ],
          };
        }
        return {
          'code': 200,
          'album': {
            'id': 21,
            'name': 'Album',
            'artists': [
              {'id': 11, 'name': 'Artist'},
            ],
            'publishTime': DateTime.utc(2023, 7, 28).millisecondsSinceEpoch,
          },
          'songs': [
            {'id': 3},
          ],
        };
      });
      final artist = await r.artist('11');
      expect(artist.hotSongs.map((s) => s.id), ['2', '1']);
      expect(artist.artist.aliases, ['Translated', 'Other']);
      expect(artist.artist.followed, isTrue);
      final album = await r.album('21');
      expect(album.album.publishedAt, DateTime.utc(2023, 7, 28));
      expect(album.songs.single.albumId, '21');
      expect(album.songs.single.artists.single.id, '11');
      expect(album.songs.single.artist, 'Artist');
      await expectLater(r.album('wrong'), throwsA(isA<MusicFailure>()));
      await expectLater(r.album('22'), throwsA(isA<MusicFailure>()));
    },
  );
  // Latest songs require website POST and follow-up details; unordered or missing detail rows must not change requested order.
  test('latest songs use web form and ordered metadata hydration', () async {
    final paths = <String>[];
    final r = await repository((request) {
      paths.add(request.uri.path);
      if (request.uri.path == '/api/v1/artist/songs') {
        expect(request.method, 'POST');
        expect((request.data as Map).map((k, v) => MapEntry('$k', '$v')), {
          'id': '11',
          'order': 'time',
          'limit': '100',
          'offset': '0',
        });
        return {
          'code': 200,
          'songs': [
            {'id': 3},
            {'id': 1},
            {'id': 2},
            {'id': 3},
          ],
        };
      }
      expect(request.uri.host, 'interfacepc.music.163.com');
      return {
        'code': 200,
        'songs': [
          {'id': 1, 'name': 'One'},
          {'id': 3, 'name': 'Three'},
        ],
      };
    });
    expect((await r.artistLatestSongs('11')).map((s) => s.id), ['3', '1']);
    expect(paths, ['/api/v1/artist/songs', '/eapi/v3/song/detail']);
  });
  // Offsets consume raw album rows even when duplicate or invalid IDs are filtered; an empty page must terminate paging.
  test(
    'album paging consumes raw offsets and terminates empty pages',
    () async {
      final r = await repository((request) {
        expect(request.queryParameters['limit'], 30);
        return {
          'code': 200,
          'more': true,
          'hotAlbums': request.queryParameters['offset'] == 0
              ? [
                  {'id': 21},
                  {'id': 21},
                  {'id': 0},
                ]
              : [],
        };
      });
      final page = await r.artistAlbums('11');
      expect(page.albums.map((a) => a.id), ['21']);
      expect(page.nextOffset, 3);
      expect(page.hasMore, isTrue);
      expect((await r.artistAlbums('11', offset: 3)).hasMore, isFalse);
    },
  );
  // Following uses Go's website form and rejects failures without automatic retries; a stale response cannot cross logout.
  test('follow website transport isolates late session responses', () async {
    final paths = <String>[];
    Completer<Map<String, dynamic>>? blocked;
    var code = 200;
    final r = await repository((request) {
      paths.add(request.uri.path);
      expect(request.uri.host, 'music.163.com');
      expect((request.data as Map).map((k, v) => MapEntry('$k', '$v')), {
        'artistId': '11',
        'artistIds': '[11]',
      });
      expect(
        request.headers['Cookie'],
        contains('MUSIC_U=fake-catalog-session'),
      );
      return blocked?.future ?? {'code': code};
    });
    await r.followArtist('11', true);
    code = -460;
    await expectLater(
      r.followArtist('11', false),
      throwsA(isA<MusicFailure>()),
    );
    expect(paths, ['/api/artist/sub', '/api/artist/unsub']);
    blocked = Completer<Map<String, dynamic>>();
    final pending = r.followArtist('11', false);
    final assertion = expectLater(pending, throwsA(isA<MusicFailure>()));
    await Future<void>.delayed(Duration.zero);
    await r.logout();
    blocked.complete({'code': 200});
    await assertion;
    expect(paths.length, 3);
    await expectLater(r.followArtist('11', true), throwsA(isA<MusicFailure>()));
    expect(paths.length, 3);
  });
}
