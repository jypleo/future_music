import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/network/netease_repository.dart';
import 'package:mygo_music_mobile/core/storage/session_store.dart';
import 'package:pointycastle/export.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Store implements SessionStore {
  @override
  Future<String?> read() async => jsonEncode({'MUSIC_U': 'fake-test-session'});
  @override
  Future<void> write(String value) async {}
  @override
  Future<void> clear() async {}
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);
  final FutureOr<Map<String, dynamic>> Function(
    RequestOptions,
    Map<String, dynamic>,
  )
  respond;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final hex = (options.data as Map)['params'] as String;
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
    expect(fields.first, '/api/${options.uri.path.substring(6)}');
    final body = jsonDecode(fields[1]) as Map<String, dynamic>;
    body.remove('header');
    body.remove('e_r');
    return ResponseBody.fromString(
      jsonEncode(await respond(options, body)),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Future<NeteaseRepository> _repository(_Adapter adapter) async {
  SharedPreferences.setMockInitialValues({});
  final repository = NeteaseRepository(
    client: Dio()..httpClientAdapter = adapter,
    storage: _Store(),
  );
  await repository.initialize();
  return repository;
}

void main() {
  // Playlist mutations must carry Go-compatible paths and encrypted fields, and a create response containing only the top-level ID must remain usable.
  test('playlist mutation EAPI contracts and create ID fallback', () async {
    final calls = <(String, Map<String, dynamic>)>[];
    final repository = await _repository(
      _Adapter((request, body) {
        calls.add((request.uri.path, body));
        return {
          'code': 200,
          if (request.uri.path.endsWith('/create')) 'id': 123,
        };
      }),
    );
    final playlist = await repository.createPlaylist(' New ');
    expect(playlist.id, '123');
    expect(playlist.name, 'New');
    await repository.renamePlaylist('123', ' Renamed ');
    await repository.changePlaylistSongs('123', ['2', '3', '2'], add: true);
    await repository.changePlaylistSongs('123', ['2'], add: false);
    await repository.setPlaylistSubscribed('456', true);
    await repository.setPlaylistSubscribed('456', false);
    await repository.deletePlaylist('123');
    expect(calls.map((c) => c.$1), [
      '/eapi/playlist/create',
      '/eapi/playlist/update/name',
      '/eapi/playlist/manipulate/tracks',
      '/eapi/playlist/manipulate/tracks',
      '/eapi/playlist/subscribe',
      '/eapi/playlist/unsubscribe',
      '/eapi/playlist/remove',
    ]);
    expect(calls.map((c) => c.$2), [
      {'name': 'New', 'privacy': '0', 'type': 'NORMAL'},
      {'id': '123', 'name': 'Renamed'},
      {'op': 'add', 'pid': '123', 'trackIds': '[2,3]', 'imme': 'true'},
      {'op': 'del', 'pid': '123', 'trackIds': '[2]', 'imme': 'true'},
      {'id': '456'},
      {'id': '456'},
      {'ids': '[123]'},
    ]);
  });

  // Only an explicit 512 response allows one doubled-ID compatibility request; duplicates and other rejections must not trigger blind retries.
  test('512 compatibility, duplicate handling and rejected writes', () async {
    final tracks = <String>[];
    var code = 512;
    final repository = await _repository(
      _Adapter((request, body) {
        tracks.add(body['trackIds'] as String);
        return {'code': code == 512 && tracks.length == 2 ? 200 : code};
      }),
    );
    await repository.changePlaylistSongs('123', ['2', '3'], add: true);
    expect(tracks, ['[2,3]', '[2,3,2,3]']);
    code = 502;
    await expectLater(
      repository.changePlaylistSongs('123', ['2'], add: true),
      throwsA(isA<MusicFailure>().having((e) => e.code, 'duplicate', 502)),
    );
    await expectLater(
      repository.changePlaylistSongs('123', ['2'], add: false),
      throwsA(isA<MusicFailure>()),
    );
    expect(tracks.length, 4);
    code = 403;
    await expectLater(
      repository.changePlaylistSongs('123', ['2'], add: true),
      throwsA(isA<MusicFailure>()),
    );
    expect(tracks.length, 5);
    await expectLater(
      repository.createPlaylist(''),
      throwsA(isA<MusicFailure>()),
    );
    await expectLater(
      repository.changePlaylistSongs('123', ['bad'], add: true),
      throwsA(isA<MusicFailure>()),
    );
    expect(tracks.length, 5);
  });

  // A logout while a 512 response is pending must stop the second write from being sent with another session's credentials.
  test('session change prevents compatibility second write', () async {
    final response = Completer<Map<String, dynamic>>();
    var calls = 0;
    final repository = await _repository(
      _Adapter((_, _) {
        calls++;
        return response.future;
      }),
    );
    final pending = repository.changePlaylistSongs('123', ['2'], add: true);
    final assertion = expectLater(pending, throwsA(isA<MusicFailure>()));
    await Future<void>.delayed(Duration.zero);
    await repository.logout();
    response.complete({'code': 512});
    await assertion;
    expect(calls, 1);
  });
  // Missing success codes and malformed create identities must fail instead of reporting a successful account write.
  test('write requires explicit success and a valid created ID', () async {
    var response = <String, dynamic>{
      'code': 200,
      'playlist': {'id': 0, 'name': ''},
      'id': 123,
    };
    final repository = await _repository(_Adapter((_, _) => response));
    final created = await repository.createPlaylist('New');
    expect(created.id, '123');
    expect(created.name, 'New');
    response = {'code': 200};
    await expectLater(
      repository.createPlaylist('New'),
      throwsA(isA<MusicFailure>()),
    );
    response = {};
    await expectLater(
      repository.renamePlaylist('123', 'New'),
      throwsA(isA<MusicFailure>()),
    );
    await expectLater(
      repository.deletePlaylist('123'),
      throwsA(isA<MusicFailure>()),
    );
    await expectLater(
      repository.setPlaylistSubscribed('456', true),
      throwsA(isA<MusicFailure>()),
    );
  });
}
