import 'dart:convert';
import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'package:dio/dio.dart';
import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/music.dart';
import '../models/catalog.dart';
import '../models/charts.dart';
import '../models/audio_quality.dart';
import '../models/radio.dart';
import '../models/music_platform.dart';
import '../models/music_source.dart';
import '../storage/session_store.dart';
import 'eapi.dart';

typedef Json = Map<String, dynamic>;

Uri? artworkUri(dynamic raw) {
  final uri = Uri.tryParse(raw?.toString() ?? '');
  if (uri == null ||
      !uri.hasAuthority ||
      !['http', 'https'].contains(uri.scheme)) {
    return null;
  }
  return uri.replace(scheme: 'https');
}

Song decodeSong(Json json) {
  final album = (json['al'] ?? json['album'] ?? <String, dynamic>{}) as Json;
  final artists = (json['ar'] ?? json['artists'] ?? []) as List;
  final ms = (json['dt'] ?? json['duration']) as num?;
  return Song(
    id: '${json['id']}',
    name: json['name'] as String? ?? '未知歌曲',
    artist: artists.map((a) => a['name']).whereType<String>().join(' / '),
    album: album['name'] as String? ?? '',
    albumId: catalogId(album['id']),
    artists: decodeArtistRefs(artists),
    artwork: artworkUri(album['picUrl']),
    duration: ms == null ? null : Duration(milliseconds: ms.toInt()),
  );
}

bool _radioPlayable(Json song, [Json? privilege]) {
  if (((song['programId'] as num?) ?? 0) > 0) return false;
  final access =
      privilege ??
      (song['privilege'] is Json ? song['privilege'] as Json : null);
  if (access != null) {
    return ((access['st'] as num?) ?? 0) >= 0 &&
        ((access['pl'] as num?) ?? 0) > 0;
  }
  return song['fee'] != 1 && song['fee'] != 4;
}

Playlist decodePlaylist(Json json) => Playlist(
  id: '${json['id']}',
  name: json['name'] as String? ?? '未命名歌单',
  artwork: artworkUri(json['coverImgUrl'] ?? json['picUrl']),
  creator: (json['creator'] as Json?)?['nickname'] as String? ?? '',
  creatorId: '${(json['creator'] as Json?)?['userId'] ?? ''}',
  subscribed: json['subscribed'] == true,
  specialType: (json['specialType'] as num?)?.toInt() ?? 0,
  count: (json['trackCount'] as num?)?.toInt() ?? 0,
  description: json['description'] as String? ?? '',
  playCount: ((json['playCount'] ?? json['playcount']) as num?)?.toInt() ?? 0,
  updateFrequency: json['updateFrequency'] as String? ?? '',
);

String catalogId(dynamic value) {
  final id = '$value';
  return (int.tryParse(id) ?? 0) > 0 ? id : '';
}

List<ArtistRef> decodeArtistRefs(dynamic raw) {
  if (raw is! List) return [];
  final seen = <String>{};
  return [
    for (final row in raw.whereType<Json>())
      if (catalogId(row['id']).isNotEmpty && seen.add(catalogId(row['id'])))
        ArtistRef(catalogId(row['id']), row['name'] as String? ?? '未知歌手'),
  ];
}

AlbumProfile decodeAlbum(Json raw) {
  final ms = raw['publishTime'];
  final date = ms is num && ms > 0 && ms < 8640000000000000
      ? DateTime.fromMillisecondsSinceEpoch(ms.toInt(), isUtc: true)
      : null;
  return AlbumProfile(
    id: catalogId(raw['id']),
    name: raw['name'] as String? ?? '未知专辑',
    artwork: artworkUri(raw['picUrl']),
    artists: decodeArtistRefs(
      raw['artists'] ?? (raw['artist'] is Json ? [raw['artist']] : []),
    ),
    publishedAt: date,
    description: raw['description'] as String? ?? '',
    company: raw['company'] as String? ?? '',
    count: (raw['size'] as num?)?.toInt() ?? 0,
    type: raw['subType'] as String? ?? raw['type'] as String? ?? '',
  );
}

class NeteaseRepository
    implements
        MusicRepository,
        ChartsRepository,
        CommentRepository,
        LibraryRepository,
        PlaylistEditingRepository,
        CatalogRepository,
        RadioRepository,
        PlatformRepository {
  @override
  MusicPlatform get platform => MusicPlatform.netease;

  @override
  Future<LoginQr> createLoginQr() async {
    final key = await qrKey();
    return LoginQr(
      key: key,
      instruction: '请使用网易云音乐 App 扫描二维码',
      url: 'https://music.163.com/login?codekey=$key',
    );
  }

  @override
  Future<int> pollLoginQr(String key) => pollQr(key);
  NeteaseRepository({
    Dio? client,
    SessionStore? storage,
    DateTime Function()? now,
    Future<void> Function(Duration)? retryDelay,
  }) : _http =
           client ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 15),
               receiveTimeout: const Duration(seconds: 20),
               // NetEase may return a JSON business response with HTTP 401/403.
               // Parse it before treating the transport status as a hard failure.
               validateStatus: (_) => true,
             ),
           ),
       _storage = storage ?? const SecureSessionStore(),
       _now = now ?? DateTime.now,
       _retryDelay =
           retryDelay ?? ((duration) => Future<void>.delayed(duration)) {
    // Some NetEase login responses use HTTP 401/403 for a JSON business body.
    // Keep those responses available to the protocol decoder below.
    _http.options.validateStatus = (_) => true;
  }
  final Dio _http;
  final SessionStore _storage;
  final DateTime Function() _now;
  final Future<void> Function(Duration) _retryDelay;
  static const _getMaxAttempts = 3;
  static const _getRetryDelays = <Duration>[
    Duration(milliseconds: 250),
    Duration(milliseconds: 750),
  ];
  static const _retryableGetStatusCodes = {408, 425, 500, 502, 503, 504};
  DateTime? _playbackRetryAt;
  int? _playbackRestrictionCode;
  DateTime? _qualityRetryAt;
  int? _qualityRestrictionCode;
  final _cookies = <String, String>{};
  String? _scopeSeed;
  int? _refreshedAtMs;
  Future<bool>? _refreshing;
  void Function(String scope)? onPlaybackScopeChanged;
  // Session-bound scopes allow offline startup and never persist the credential itself.
  @override
  String get playbackScope {
    final session = _scopeSeed ?? _cookies['MUSIC_U'];
    return session == null
        ? 'guest'
        : sha256.convert(utf8.encode(session)).toString();
  }

  String _device = '';
  int _epoch = 0;
  Future<void> _sessionTail = Future.value();
  static const _cookieNames = {'MUSIC_U', '__csrf', 'NMTID', 'MUSIC_A'};
  static const _metaScopeSeed = '_scopeSeed';
  static const _metaRefreshedAt = '_refreshedAt';
  static const _refreshInterval = Duration(hours: 24);
  static const _playlistDetailPath = '/api/v6/playlist/detail';
  static const _playbackPaths = {
    '/api/song/enhance/player/url',
    '/api/song/enhance/player/url/v1',
  };

  Future<Response<dynamic>> _getWithRetry(
    String url, {
    Json? queryParameters,
    required Options options,
  }) async {
    final epoch = _epoch;
    for (var attempt = 0; attempt < _getMaxAttempts; attempt++) {
      if (epoch != _epoch) throw const MusicFailure('会话已更改，请重新操作');
      try {
        final response = await _http.get<dynamic>(
          url,
          queryParameters: queryParameters,
          options: options,
        );
        if (!_shouldRetryGetResponse(response) ||
            attempt == _getMaxAttempts - 1) {
          return response;
        }
      } on DioException catch (error) {
        if (!_shouldRetryGetError(error) || attempt == _getMaxAttempts - 1) {
          rethrow;
        }
      }
      await _retryDelay(_getRetryDelays[attempt]);
    }
    throw StateError('GET retry loop exited unexpectedly');
  }

  bool _shouldRetryGetResponse(Response<dynamic> response) =>
      _retryableGetStatusCodes.contains(response.statusCode);

  bool _shouldRetryGetError(DioException error) {
    final status = error.response?.statusCode;
    if (status != null) return _retryableGetStatusCodes.contains(status);
    return switch (error.type) {
      DioExceptionType.connectionError ||
      DioExceptionType.connectionTimeout ||
      DioExceptionType.receiveTimeout ||
      DioExceptionType.sendTimeout => true,
      _ => false,
    };
  }

  @override
  Future<void> initialize() async {
    final prefs = await SharedPreferences.getInstance();
    _device = prefs.getString('netease.device') ?? '';
    if (_device.length != 52) {
      final random = Random.secure();
      _device = List.generate(
        52,
        (_) => random.nextInt(16).toRadixString(16),
      ).join().toUpperCase();
      await prefs.setString('netease.device', _device);
    }
    final saved = await _storage.read();
    if (saved != null) {
      try {
        final data = jsonDecode(saved);
        if (data is! Json) throw const FormatException('Invalid session');
        for (final name in _cookieNames) {
          if (data[name] is String && _validCookie(data[name] as String)) {
            _cookies[name] = data[name] as String;
          }
        }
        if (data[_metaScopeSeed] is String &&
            _validCookie(data[_metaScopeSeed] as String) &&
            _cookies.containsKey('MUSIC_U')) {
          _scopeSeed = data[_metaScopeSeed] as String;
        }
        if (data[_metaRefreshedAt] is num &&
            (data[_metaRefreshedAt] as num) > 0) {
          _refreshedAtMs = (data[_metaRefreshedAt] as num).toInt();
        }
      } on FormatException {
        await _storage.clear();
      }
    }
  }

  Map<String, dynamic> _serializeSession(
    Map<String, String> cookies, {
    String? scopeSeed,
    int? refreshedAtMs,
  }) => {
    ...cookies,
    _metaScopeSeed: ?scopeSeed,
    _metaRefreshedAt: ?refreshedAtMs,
  };

  Future<bool> _refreshSession(int epoch) {
    final existing = _refreshing;
    if (existing != null) return existing;
    final task = _performRefresh(epoch);
    _refreshing = task;
    return task.whenComplete(() {
      if (identical(_refreshing, task)) _refreshing = null;
    });
  }

  Future<bool> _performRefresh(int epoch) async {
    if (epoch != _epoch || !_cookies.containsKey('MUSIC_U')) return false;
    try {
      final body = await _call(
        '/api/login/token/refresh',
        data: const {},
        acceptStatus: true,
        allowRefresh: false,
        preserveScope: true,
      );
      if (epoch != _epoch || !_cookies.containsKey('MUSIC_U')) return false;
      if (body['code'] != 200) return false;
      final refreshedAt = _now().millisecondsSinceEpoch;
      await _sessionWrite(() async {
        if (epoch != _epoch || !_cookies.containsKey('MUSIC_U')) return;
        _refreshedAtMs = refreshedAt;
        try {
          await _storage.write(
            jsonEncode(
              _serializeSession(
                _cookies,
                scopeSeed: _scopeSeed,
                refreshedAtMs: _refreshedAtMs,
              ),
            ),
          );
        } catch (_) {
          // 刷新时间戳落盘失败不影响已更新的内存会话。
        }
      });
      return epoch == _epoch && _cookies.containsKey('MUSIC_U');
    } catch (_) {
      return false;
    }
  }

  Future<Json> _call(
    String path, {
    Json? query,
    Json? data,
    Json? form,
    bool weapi = false,
    bool acceptStatus = false,
    bool captureSession = false,
    bool allowRefresh = true,
    bool preserveScope = false,
  }) async {
    final epoch = _epoch;
    final headers = <String, String>{
      'Referer': 'https://music.163.com/',
      'User-Agent': 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/17.0 Safari/605.1.15',
      'Cookie': _cookies.entries.map((e) => '${e.key}=${e.value}').join('; '),
    };
    try {
      late Response<dynamic> response;
      if (weapi) {
        final csrf = _cookies['__csrf'] ?? '';
        final payload = encryptWeapi({...?data, 'csrf_token': csrf});
        headers['User-Agent'] = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36 Edg/124.0.0.0';
        response = await _http.post<dynamic>(
          'https://music.163.com/weapi/${path.substring(5)}',
          queryParameters: path == _playlistDetailPath
              ? {'csrf_token': csrf}
              : null,
          data: payload,
          options: Options(
            headers: headers,
            contentType: Headers.formUrlEncodedContentType,
          ),
        );
      } else if (form != null) {
        response = await _http.post<dynamic>(
          'https://music.163.com$path',
          data: form,
          options: Options(
            headers: headers,
            contentType: Headers.formUrlEncodedContentType,
          ),
        );
      } else if (data == null) {
        response = await _getWithRetry(
          'https://music.163.com$path',
          queryParameters: query,
          options: Options(headers: headers),
        );
      } else {
        final now = _now();
        final client = <String, String>{
          'osver': 'Microsoft-Windows-10-Professional-build-19045-64bit',
          'deviceId': _device,
          'os': 'pc',
          'appver': '3.1.17.204416',
          'versioncode': '140',
          'mobilename': '',
          'buildver': '${now.millisecondsSinceEpoch ~/ 1000}',
          'resolution': '1920x1080',
          'channel': 'netease',
          'requestId':
              '${now.millisecondsSinceEpoch}_${Random.secure().nextInt(1000).toString().padLeft(4, '0')}',
          '__csrf': _cookies['__csrf'] ?? '',
          for (final name in const ['MUSIC_U', 'NMTID', '__csrf'])
            if (_cookies[name] != null) name: _cookies[name]!,
        };
        headers['User-Agent'] =
            'NeteaseMusic 9.0.90/5038 (iPhone; iOS 16.2; zh_CN)';
        // Go's EAPI client sends native-client headers without a web Referer.
        headers.remove('Referer');
        headers['Cookie'] = client.entries
            .map(
              (e) =>
                  '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}',
            )
            .join('; ');
        response = await _http.post<dynamic>(
          'https://interfacepc.music.163.com/eapi/${path.substring(5)}',
          data: {
            'params': encryptEapi(path, {
              ...data,
              'header': client,
              'e_r': false,
            }),
          },
          options: Options(
            headers: headers,
            contentType: Headers.formUrlEncodedContentType,
          ),
        );
      }
      final body = response.data is String
          ? jsonDecode(response.data as String)
          : response.data;
      if (body is! Json) throw const MusicFailure('音乐服务返回格式异常，请稍后重试');
      if (epoch != _epoch) throw const MusicFailure('会话已更改，请重新操作');
      if (captureSession && body['code'] == 803) {
        await _updateSession(
          response.headers['set-cookie'] ?? [],
          epoch,
          requireUser: true,
        );
      } else {
        await _updateSession(
          response.headers['set-cookie'] ?? [],
          epoch,
          trackingOnly: path.startsWith('/api/login/qrcode/'),
          preserveScope: preserveScope,
        );
      }
      if (epoch != _epoch) throw const MusicFailure('会话已更改，请重新操作');
      final code = body['code'];
      if (!acceptStatus && code != null && code != 200) {
        if (kDebugMode &&
            const {
              '/api/song/enhance/player/url/v1',
              '/api/song/enhance/player/url',
              '/api/v3/discovery/recommend/songs',
              '/api/v1/discovery/recommend/resource',
              '/api/toplist/detail',
              '/api/personalized/playlist',
            }.contains(path)) {
          debugPrint('Music API $path returned code $code');
        }
        if (code == 301 || code == 302) {
          if (allowRefresh &&
              _cookies.containsKey('MUSIC_U') &&
              !path.startsWith('/api/login/')) {
            if (await _refreshSession(epoch)) {
              if (epoch != _epoch) throw const MusicFailure('会话已更改，请重新操作');
              return await _call(
                path,
                query: query,
                data: data,
                form: form,
                weapi: weapi,
                acceptStatus: acceptStatus,
                captureSession: captureSession,
                allowRefresh: false,
                preserveScope: preserveScope,
              );
            }
          }
          throw const MusicFailure('请登录网易云音乐后重试');
        }
        final status = code is num ? '（服务码 ${code.toInt()}）' : '';
        if (code == -460 || code == 429) {
          if (_playbackPaths.contains(path)) {
            throw _restrictPlayback((code as num).toInt(), path);
          }
          throw MusicFailure(
            '网易云暂时限制了请求$status，请稍后再试',
            code: (code as num).toInt(),
          );
        }
        final serverMessage = body['message'] ?? body['msg'];
        if (serverMessage is String && serverMessage.trim().isNotEmpty) {
          throw MusicFailure(
            '${serverMessage.trim()}${status.isEmpty ? '' : ' $status'}',
            code: code is num ? code.toInt() : null,
          );
        }
        final operation = _playbackPaths.contains(path)
            ? '获取歌曲播放资源失败'
            : '音乐服务暂时无法完成请求';
        throw MusicFailure(
          '$operation$status，请稍后重试',
          code: code is num ? code.toInt() : null,
        );
      }
      if (epoch != _epoch) throw const MusicFailure('会话已更改，请重新操作');
      return body;
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      if (epoch != _epoch) throw const MusicFailure('会话已更改，请重新操作');
      if (status == 429 && _playbackPaths.contains(path)) {
        throw _restrictPlayback(429, path);
      }
      if (status == 401 || status == 403) {
        throw const MusicFailure('音乐服务拒绝访问，请稍后重试或重新登录');
      }
      if (error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.receiveTimeout) {
        throw const MusicFailure('音乐服务连接超时，请稍后重试');
      }
      throw const MusicFailure('网络连接失败，请检查网络后重试');
    } on FormatException {
      throw const MusicFailure('音乐服务返回格式异常，请稍后重试');
    }
  }

  @override
  Future<DiscoverFeed> discover({bool personalized = false}) async {
    final epoch = _epoch;
    final errors = <DiscoverSection, String>{};
    Future<List<T>> section<T>(
      DiscoverSection key,
      Future<List<T>> Function() load,
    ) async {
      try {
        return await load();
      } catch (error) {
        errors[key] = error is MusicFailure ? error.message : '暂时无法加载，请重试';
        return [];
      }
    }

    Future<List<Playlist>> playlists(
      String path,
      String field, {
      Json? query,
    }) async {
      final body = await _call(path, query: query);
      final rows = body[field];
      if (rows is! List) throw const MusicFailure('暂时无法获取歌单');
      return rows.cast<Json>().map(decodePlaylist).toList();
    }

    // Match Go loadHome: daily songs, account recommendations, charts, featured.
    final daily = section(DiscoverSection.daily, () async {
      final body = await _call('/api/v3/discovery/recommend/songs');
      final rows = (body['data'] as Json?)?['dailySongs'];
      if (rows is! List) throw const MusicFailure('暂时无法获取每日推荐');
      return rows.cast<Json>().map(decodeSong).toList();
    });
    final recommended = personalized
        ? section(
            DiscoverSection.recommended,
            () =>
                playlists('/api/v1/discovery/recommend/resource', 'recommend'),
          )
        : Future.value(<Playlist>[]);
    final charts = section(
      DiscoverSection.charts,
      () => playlists('/api/toplist/detail', 'list'),
    );
    final featured = section(
      DiscoverSection.featured,
      () => playlists(
        '/api/personalized/playlist',
        'result',
        query: {'limit': 30},
      ),
    );
    await Future.wait([daily, recommended, charts, featured]);
    if (epoch != _epoch) throw const MusicFailure('会话已更改，请重新操作');
    return DiscoverFeed(
      dailySongs: await daily,
      recommendedPlaylists: await recommended,
      charts: await charts,
      featuredPlaylists: await featured,
      errors: Map.unmodifiable(errors),
      personalized: personalized,
    );
  }

  @override
  Future<List<MusicChart>> charts() async {
    final body = await _call('/api/toplist/detail');
    final rows = body['list'];
    if (rows is! List) throw const MusicFailure('暂时无法获取排行榜');
    final seen = <String>{};
    return [
      for (final row in rows.whereType<Json>())
        if (catalogId(row['id']).isNotEmpty && seen.add(catalogId(row['id'])))
          MusicChart(
            decodePlaylist(row),
            preview: [
              if (row['tracks'] is List)
                for (final track
                    in (row['tracks'] as List).whereType<Json>().take(3))
                  if (track['first'] is String &&
                      (track['first'] as String).trim().isNotEmpty)
                    ChartTrack(
                      track['first'] as String,
                      track['second'] as String? ?? '',
                    ),
            ],
          ),
    ];
  }

  @override
  Future<SearchPage> search(
    String query, {
    SearchCategory category = SearchCategory.songs,
    int offset = 0,
  }) async {
    final text = query.trim();
    if (text.isEmpty || offset < 0) {
      throw const MusicFailure('搜索请求参数无效');
    }
    final body = await _call(
      '/api/cloudsearch/pc',
      query: {
        's': text,
        'type': category.apiType,
        'limit': 30,
        'offset': offset,
        'total': 'true',
      },
    );
    final result = body['result'] as Json? ?? {};
    final rowsKey = switch (category) {
      SearchCategory.songs => 'songs',
      SearchCategory.artists => 'artists',
      SearchCategory.albums => 'albums',
      SearchCategory.playlists => 'playlists',
      SearchCategory.users => 'userprofiles',
    };
    final rawCount = (result[rowsKey] as List?)?.length ?? 0;
    switch (category) {
      case SearchCategory.songs:
        return SearchPage(
          rawCount: rawCount,
          songs: _decodeSearchSongs(result['songs']),
          total: (result['songCount'] as num?)?.toInt() ?? 0,
        );
      case SearchCategory.artists:
        return SearchPage(
          rawCount: rawCount,
          artists: _decodeSearchArtists(result['artists']),
          total: (result['artistCount'] as num?)?.toInt() ?? 0,
        );
      case SearchCategory.albums:
        return SearchPage(
          rawCount: rawCount,
          albums: _decodeSearchAlbums(result['albums']),
          total: (result['albumCount'] as num?)?.toInt() ?? 0,
        );
      case SearchCategory.playlists:
        return SearchPage(
          rawCount: rawCount,
          playlists: _decodeSearchPlaylists(result['playlists']),
          total: (result['playlistCount'] as num?)?.toInt() ?? 0,
        );
      case SearchCategory.users:
        return SearchPage(
          rawCount: rawCount,
          users: _decodeSearchUsers(result['userprofiles']),
          total: (result['userprofileCount'] as num?)?.toInt() ?? 0,
        );
    }
  }

  List<Song> _decodeSearchSongs(dynamic raw) {
    if (raw is! List) return [];
    return [
      for (final row in raw.whereType<Json>())
        if (catalogId(row['id']).isNotEmpty) decodeSong(row),
    ];
  }

  List<SearchArtist> _decodeSearchArtists(dynamic raw) {
    if (raw is! List) return [];
    return [
      for (final row in raw.whereType<Json>())
        if (catalogId(row['id']).isNotEmpty)
          SearchArtist(
            id: catalogId(row['id']),
            name: row['name'] as String? ?? '未知歌手',
            artwork: artworkUri(row['picUrl'] ?? row['img1v1Url']),
          ),
    ];
  }

  List<SearchAlbum> _decodeSearchAlbums(dynamic raw) {
    if (raw is! List) return [];
    return [
      for (final row in raw.whereType<Json>())
        if (catalogId(row['id']).isNotEmpty)
          SearchAlbum(
            id: catalogId(row['id']),
            name: row['name'] as String? ?? '未知专辑',
            artwork: artworkUri(row['picUrl']),
            artist:
                ((row['artist'] as Json?)?['name'] as String?) ??
                ((row['artists'] as List?)
                        ?.whereType<Json>()
                        .map((artist) => artist['name'] as String?)
                        .whereType<String>()
                        .join(' / ') ??
                    ''),
          ),
    ];
  }

  List<Playlist> _decodeSearchPlaylists(dynamic raw) {
    if (raw is! List) return [];
    return [
      for (final row in raw.whereType<Json>())
        if (catalogId(row['id']).isNotEmpty) decodePlaylist(row),
    ];
  }

  List<Profile> _decodeSearchUsers(dynamic raw) {
    if (raw is! List) return [];
    return [
      for (final row in raw.whereType<Json>())
        if (catalogId(row['userId']).isNotEmpty)
          Profile(
            catalogId(row['userId']),
            row['nickname'] as String? ?? '未知用户',
            artworkUri(row['avatarUrl']),
          ),
    ];
  }

  @override
  Future<PlaylistPage> playlist(String id, {int offset = 0}) async {
    final epoch = _epoch;
    final raw = await _playlistDetail(id);
    final tracks = _playlistTracks(raw);
    final page = tracks.skip(offset).take(100).toList();
    if (epoch != _epoch) throw const MusicFailure('会话已更改，请重新操作');
    final missing = await songDetails([
      for (final entry in page)
        if (entry.track == null) entry.id,
    ]);
    if (epoch != _epoch) throw const MusicFailure('会话已更改，请重新操作');
    final byId = {for (final song in missing) song.id: song};
    return PlaylistPage(decodePlaylist(raw), [
      for (final entry in page)
        if (entry.track case final track?)
          decodeSong(track)
        else
          ?byId[entry.id],
    ], total: tracks.length);
  }

  Future<Json> _playlistDetail(String id, {bool weapi = false}) async {
    final parameters = {'id': id, 'n': 1000, 's': 0};
    final body = await _call(
      _playlistDetailPath,
      query: weapi ? null : parameters,
      data: weapi ? parameters : null,
      weapi: weapi,
    );
    final raw = body['playlist'];
    if (raw is! Json) throw const MusicFailure('歌单不存在或暂时无法访问');
    return raw;
  }

  List<({String id, Json? track})> _playlistTracks(Json raw) {
    final tracks = <({String id, Json? track})>[];
    final seenIds = <String>{};
    if (raw['tracks'] case final List rows) {
      for (final row in rows.whereType<Json>()) {
        final id = catalogId(row['id']);
        if (id.isNotEmpty && seenIds.add(id)) {
          tracks.add((id: id, track: row));
        }
      }
    }
    // 部分 tracks 数组仍决定已包含曲目的顺序，缺失的 ID 按 trackIds 顺序去重补齐。
    if (raw['trackIds'] case final List ids) {
      for (final row in ids.whereType<Json>()) {
        final id = catalogId(row['id']);
        if (id.isNotEmpty && seenIds.add(id)) {
          tracks.add((id: id, track: null));
        }
      }
    }
    return tracks;
  }

  @override
  Future<StreamSource> stream(
    String songId, {
    AudioQuality quality = AudioQuality.exhigh,
  }) async {
    final advanced = quality.bitrate == null;
    final path = advanced
        ? '/api/song/enhance/player/url/v1'
        : '/api/song/enhance/player/url';
    final retryAt = advanced ? _qualityRetryAt : _playbackRetryAt;
    final restrictionCode = advanced
        ? _qualityRestrictionCode
        : _playbackRestrictionCode;
    if (retryAt != null && _now().isBefore(retryAt)) {
      final seconds = (retryAt.difference(_now()).inMilliseconds + 999) ~/ 1000;
      throw MusicFailure(
        '${restrictionCode == -460 ? '网易云风控暂时限制播放' : '播放请求过于频繁'}，请 $seconds 秒后重试（$restrictionCode）',
        code: restrictionCode,
      );
    }
    final body = await _call(
      // Site endpoints preserve the working web session for quality changes too.
      path,
      query: {
        'ids': '[$songId]',
        if (!advanced) 'br': quality.bitrate,
        if (advanced) ...{
          'level': quality.level,
          'encodeType': quality == AudioQuality.vivid ? 'mp3' : 'flac',
          if (quality == AudioQuality.sky) 'immerseType': 'ste',
        },
      },
    );
    final rows = body['data'] as List? ?? [];
    if (rows.isEmpty) throw const MusicFailure('这首歌暂时无法播放');
    final row = rows.first as Json;
    final code = (row['code'] as num?)?.toInt();
    if (code != null && code != 200) {
      if (code == -460 || code == 429) throw _restrictPlayback(code, path);
      throw MusicFailure('当前歌曲或账号暂不支持此音质（$code）', code: code);
    }
    if (row['freeTrialInfo'] != null) {
      throw const MusicFailure('这首歌需要相应会员权限，当前不播放试听片段');
    }
    final uri = artworkUri(row['url']);
    if (uri == null) throw const MusicFailure('歌曲暂无可用音源，可能需要登录或相应版权权限');
    final bitrate = (row['br'] as num?)?.toInt() ?? 0;
    final reported = row['level'] as String?;
    final format = (row['type'] as String?)?.toLowerCase();
    return StreamSource(
      uri,
      (reported != null && reported.isNotEmpty)
          ? reported
          :
            // A FLAC bitrate cannot identify Hi-Res or a spatial rendering mode.
            (format == null || format == 'mp3')
          ? switch (bitrate) {
              >= 320000 => 'exhigh',
              >= 192000 => 'higher',
              > 0 => 'standard',
              _ => 'unknown',
            }
          : 'unknown',
      format: format,
    );
  }

  MusicFailure _restrictPlayback(int code, String path) {
    if (path.endsWith('/v1')) {
      _qualityRetryAt = _now().add(const Duration(seconds: 30));
      _qualityRestrictionCode = code;
    } else {
      _playbackRetryAt = _now().add(const Duration(seconds: 30));
      _playbackRestrictionCode = code;
    }
    return MusicFailure(
      '${code == -460 ? '网易云风控暂时限制播放' : '播放请求过于频繁'}（$code），请 30 秒后重试',
      code: code,
    );
  }

  @override
  Future<SongLyrics> lyrics(String songId) async {
    final epoch = _epoch;
    final body = await _call(
      '/api/song/lyric',
      query: {'id': songId, 'lv': 1, 'tv': -1},
    );
    String lyric(Json payload, String key) {
      final section = payload[key];
      return section is Json && section['lyric'] is String
          ? section['lyric'] as String
          : '';
    }

    var yrc = '';
    try {
      final words = await _call(
        '/api/song/lyric/v1',
        data: {
          'id': songId,
          'cp': false,
          'tv': 0,
          'lv': 0,
          'rv': 0,
          'kv': 0,
          'yv': 0,
          'ytv': 0,
          'yrv': 0,
        },
      );
      yrc = lyric(words, 'yrc');
    } on MusicFailure {
      // Word timing is optional; ordinary lyrics remain usable on failure.
    }
    if (epoch != _epoch) throw const MusicFailure('会话已更改，请重新操作');
    return SongLyrics(lrc: lyric(body, 'lrc'), yrc: yrc);
  }

  @override
  Future<List<Song>> personalFm(RadioMode mode) async {
    _checkRadioSession();
    if (!mode.isFm) throw const MusicFailure('请选择私人 FM 推荐类型');
    final epoch = _epoch;
    final body = await _call(
      '/api/v1/radio/get',
      data: {'mode': mode.apiValue, 'limit': 3},
    );
    final rows = body['data'];
    if (rows is! List) throw const MusicFailure('私人 FM 返回格式异常，请重试');
    final ids = rows
        .whereType<Json>()
        .map((row) => catalogId(row['id']))
        .where((id) => id.isNotEmpty)
        .toSet()
        .take(100)
        .toList();
    final songs = await _songDetails(ids, playableOnly: true);
    if (epoch != _epoch) throw const MusicFailure('会话已更改，请重新操作');
    return songs;
  }

  @override
  Future<void> trashFm(String songId) async {
    _checkRadioSession();
    if (catalogId(songId).isEmpty) throw const MusicFailure('歌曲信息无效');
    await _call(
      '/api/radio/trash/add',
      data: {'songId': songId, 'alg': 'RT', 'time': '25'},
    );
  }

  @override
  Future<List<Song>> heartSongs({
    required String songId,
    required String startSongId,
    required String playlistId,
  }) async {
    _checkRadioSession();
    if ([songId, startSongId, playlistId].any((id) => catalogId(id).isEmpty)) {
      throw const MusicFailure('心动模式缺少歌曲或喜欢歌单，请刷新重试');
    }
    final body = await _call(
      '/api/playmode/intelligence/list',
      data: {
        'songId': songId,
        'startMusicId': startSongId,
        'playlistId': playlistId,
        'type': 'fromPlayOne',
        'count': 1,
      },
    );
    final rows = body['data'];
    if (rows is! List) throw const MusicFailure('心动推荐返回格式异常，请重试');
    final seen = <String>{};
    return [
      for (final row in rows.whereType<Json>())
        if (row['songInfo'] is Json)
          if (_radioPlayable(row['songInfo'] as Json) &&
              catalogId((row['songInfo'] as Json)['id']).isNotEmpty &&
              seen.add('${(row['songInfo'] as Json)['id']}'))
            decodeSong(row['songInfo'] as Json),
    ];
  }

  void _checkRadioSession() {
    if (!_cookies.containsKey('MUSIC_U')) throw const MusicFailure('请先登录网易云音乐');
  }

  @override
  Future<CommentPage> comments(
    String songId, {
    int offset = 0,
    int limit = 20,
  }) async {
    if ((int.tryParse(songId) ?? 0) <= 0 || offset < 0 || limit <= 0) {
      throw const MusicFailure('评论请求参数无效');
    }
    final body = await _call(
      '/api/v1/resource/comments/R_SO_4_$songId',
      query: {'offset': offset, 'limit': limit},
    );
    return CommentPage(
      hot: _decodeComments(body['hotComments']),
      comments: _decodeComments(body['comments']),
      total: (body['total'] as num?)?.toInt() ?? 0,
      more: body['more'] == true,
    );
  }

  @override
  Future<List<SongComment>> commentReplies(
    String songId,
    String commentId, {
    int limit = 20,
  }) async {
    _validateCommentIds(songId, commentId);
    final body = await _call(
      '/api/resource/comment/floor/get',
      data: {
        'parentCommentId': commentId,
        'threadId': 'R_SO_4_$songId',
        'limit': limit,
        'time': -1,
      },
      weapi: true,
    );
    final data = body['data'] is Json ? body['data'] as Json : body;
    return _decodeComments(data['comments'] ?? body['comments']);
  }

  @override
  Future<void> likeComment(String songId, String commentId, bool liked) async {
    _validateCommentIds(songId, commentId);
    await _call(
      '/api/v1/comment/${liked ? 'like' : 'unlike'}',
      data: {'threadId': 'R_SO_4_$songId', 'commentId': commentId},
    );
  }

  @override
  Future<void> publishComment(String songId, String content) async {
    _validateCommentId(songId);
    final text = content.trim();
    if (text.isEmpty || text.runes.length > 1000) {
      throw const MusicFailure('评论内容不能为空且不能超过 1000 字');
    }
    await _call(
      '/api/resource/comments/add',
      data: {
        'threadId': 'R_SO_4_$songId',
        'content': text,
        'resourceType': '0',
        'expressionPicId': '-1',
        'bubbleId': '-1',
      },
      weapi: true,
    );
  }

  @override
  Future<void> replyComment(
    String songId,
    String commentId,
    String content,
  ) async {
    _validateCommentIds(songId, commentId);
    final text = content.trim();
    if (text.isEmpty || text.runes.length > 1000) {
      throw const MusicFailure('回复内容不能为空且不能超过 1000 字');
    }
    await _call(
      '/api/v1/resource/comments/reply',
      data: {
        'threadId': 'R_SO_4_$songId',
        'commentId': commentId,
        'content': text,
        'resourceType': '0',
      },
      weapi: true,
    );
  }

  void _validateCommentId(String songId) {
    if ((int.tryParse(songId) ?? 0) <= 0) {
      throw const MusicFailure('评论请求参数无效');
    }
  }

  void _validateCommentIds(String songId, String commentId) {
    _validateCommentId(songId);
    if ((int.tryParse(commentId) ?? 0) <= 0) {
      throw const MusicFailure('评论编号无效');
    }
  }

  List<SongComment> _decodeComments(dynamic raw) {
    if (raw is! List) return [];
    return raw.whereType<Json>().map(_decodeComment).toList();
  }

  SongComment _decodeComment(Json raw) {
    final user = (raw['user'] as Json?) ?? const <String, dynamic>{};
    final replies = raw['beReplied'] is List
        ? (raw['beReplied'] as List).whereType<Json>().toList()
        : const <Json>[];
    final reply = replies.isEmpty ? null : replies.first;
    final replyUser = reply?['user'] as Json?;
    final floor = raw['showFloorComment'] as Json?;
    final time = (raw['time'] as num?)?.toInt() ?? 0;
    return SongComment(
      id: '${raw['commentId'] ?? raw['commentID'] ?? ''}',
      user: CommentUser(
        name: user['nickname'] as String? ?? '音乐爱好者',
        avatar: artworkUri(user['avatarUrl']),
      ),
      content: raw['content'] as String? ?? '',
      createdAt: DateTime.fromMillisecondsSinceEpoch(time),
      likedCount: (raw['likedCount'] as num?)?.toInt() ?? 0,
      liked: raw['liked'] == true,
      replyCount: (floor?['replyCount'] as num?)?.toInt() ?? 0,
      repliedUser: replyUser?['nickname'] as String?,
      repliedContent: reply?['content'] as String?,
      location: (raw['ipLocation'] as Json?)?['location'] as String? ?? '',
    );
  }

  Future<String> qrKey() async {
    cancelLogin();
    // The public GET endpoint creates the same type-3 challenge. Unlike the
    // native POST, it can recover first-connection failures via GET-only retry.
    final body = await _call('/api/login/qrcode/unikey', query: {'type': 3});
    final key = body['unikey'] as String?;
    if (key == null || key.isEmpty) throw const MusicFailure('无法生成登录二维码');
    return key;
  }

  Future<int> pollQr(String key) async {
    final body = await _call(
      '/api/login/qrcode/client/login',
      data: {'key': key, 'type': 3},
      acceptStatus: true,
      captureSession: true,
    );
    return (body['code'] as num?)?.toInt() ?? 800;
  }

  Future<void> sendSmsCode(String phone, {String countryCode = '86'}) async {
    final normalized = phone.trim();
    if (!RegExp(r'^\d{5,20}$').hasMatch(normalized)) {
      throw const MusicFailure('请输入有效的手机号');
    }
    if (!RegExp(r'^\d{1,6}$').hasMatch(countryCode)) {
      throw const MusicFailure('国家/地区码无效');
    }
    await _call(
      '/api/sms/captcha/sent',
      data: {
        'ctcode': countryCode,
        'secrete': 'music_middleuser_pclogin',
        'cellphone': normalized,
      },
      weapi: true,
    );
  }

  Future<void> loginWithSms(
    String phone,
    String captcha, {
    String countryCode = '86',
  }) async {
    final normalized = phone.trim();
    final code = captcha.trim();
    if (!RegExp(r'^\d{5,20}$').hasMatch(normalized)) {
      throw const MusicFailure('请输入有效的手机号');
    }
    if (!RegExp(r'^\d{1,6}$').hasMatch(countryCode)) {
      throw const MusicFailure('国家/地区码无效');
    }
    if (!RegExp(r'^\d{4,8}$').hasMatch(code)) {
      throw const MusicFailure('请输入短信验证码');
    }
    cancelLogin();
    final body = await _call(
      '/api/w/login/cellphone',
      data: {
        'type': '1',
        'https': 'true',
        'phone': normalized,
        'countrycode': countryCode,
        'captcha': code,
        'remember': 'true',
      },
      weapi: true,
    );
    if (!_cookies.containsKey('MUSIC_U')) {
      throw MusicFailure(
        '登录凭据未返回，请稍后重试',
        code: (body['code'] as num?)?.toInt(),
      );
    }
  }

  @override
  Future<Profile?> account() async {
    if (!_cookies.containsKey('MUSIC_U')) return null;
    final epoch = _epoch;
    final refreshedAt = _refreshedAtMs;
    if (refreshedAt != null &&
        _now().millisecondsSinceEpoch - refreshedAt >=
            _refreshInterval.inMilliseconds) {
      await _refreshSession(epoch);
      if (epoch != _epoch) throw const MusicFailure('会话已更改，请重新操作');
    }
    final body = await _call('/api/nuser/account/get');
    final profile = body['profile'] as Json?;
    if (profile == null) {
      if (await _refreshSession(epoch)) {
        if (epoch != _epoch) throw const MusicFailure('会话已更改，请重新操作');
        final retried = await _call(
          '/api/nuser/account/get',
          allowRefresh: false,
        );
        final retriedProfile = retried['profile'] as Json?;
        if (retriedProfile != null) {
          return Profile(
            '${retriedProfile['userId']}',
            retriedProfile['nickname'] as String? ?? '音乐爱好者',
            artworkUri(retriedProfile['avatarUrl']),
          );
        }
      }
      throw const MusicFailure('登录状态已失效，请退出后重新登录');
    }
    return Profile(
      '${profile['userId']}',
      profile['nickname'] as String? ?? '音乐爱好者',
      artworkUri(profile['avatarUrl']),
    );
  }

  @override
  Future<List<Playlist>> userPlaylists(String userId) async {
    final epoch = _epoch;
    final result = <String, Playlist>{};
    for (var offset = 0; ; offset += 200) {
      final body = await _call(
        '/api/user/playlist',
        query: {'uid': userId, 'limit': 200, 'offset': offset},
      );
      if (epoch != _epoch) throw const MusicFailure('会话已更改，请重新操作');
      final rows = ((body['playlist'] ?? []) as List).cast<Json>();
      final before = result.length;
      for (final row in rows) {
        final item = decodePlaylist(row);
        result[item.id] = item;
      }
      if (body['more'] != true || rows.isEmpty || result.length == before) {
        break;
      }
    }
    return result.values.toList();
  }

  @override
  Future<List<Song>> songDetails(List<String> ids) async {
    return _songDetails(ids);
  }

  @override
  Future<SourceTrack> sourceTrack(String songId) async {
    if (!RegExp(r'^[1-9]\d*$').hasMatch(songId)) {
      throw const MusicFailure('网易云歌曲标识无效');
    }
    return SourceTrack(id: songId);
  }

  Future<List<Song>> _songDetails(
    List<String> ids, {
    bool playableOnly = false,
  }) async {
    if (ids.isEmpty) return [];
    if (ids.length > 100 || ids.any((id) => int.tryParse(id) == null)) {
      throw const MusicFailure('歌曲列表无效，请刷新重试');
    }
    final body = await _call(
      '/api/v3/song/detail',
      data: {
        'c': jsonEncode(ids.map((id) => {'id': int.parse(id)}).toList()),
      },
    );
    final rows = body['songs'];
    if (rows is! List) throw const MusicFailure('暂时无法获取歌曲信息');
    final privileges = body['privileges'];
    final access = <String, Json>{
      if (privileges is List)
        for (final row in privileges.whereType<Json>()) '${row['id']}': row,
    };
    final indexed = {
      for (final row in rows.whereType<Json>())
        if (!playableOnly || _radioPlayable(row, access['${row['id']}']))
          '${row['id']}': decodeSong(row),
    };
    return [
      for (final id in ids)
        if (indexed[id] != null) indexed[id]!,
    ];
  }

  @override
  Future<Set<String>> likedSongIds(String userId) async =>
      (await likedPlaylistSongs(userId)).ids;

  // 按页查找当前账号拥有的喜欢歌单，命中后立即停止翻页。
  Future<Playlist?> _ownedLikedPlaylist(String userId, int epoch) async {
    final seenIds = <String>{};
    for (var offset = 0; ; offset += 200) {
      final body = await _call(
        '/api/user/playlist',
        query: {'uid': userId, 'limit': 200, 'offset': offset},
      );
      if (epoch != _epoch) throw const MusicFailure('会话已更改，请重新操作');
      final rows = ((body['playlist'] ?? []) as List).cast<Json>();
      final before = seenIds.length;
      for (final row in rows) {
        final item = decodePlaylist(row);
        seenIds.add(item.id);
        if (item.isLikedSongs &&
            !item.subscribed &&
            (item.creatorId.isEmpty || item.creatorId == userId)) {
          return item;
        }
      }
      if (body['more'] != true || rows.isEmpty || seenIds.length == before) {
        return null;
      }
    }
  }

  Future<({Set<String> ids, Map<String, Song> songs})> likedPlaylistSongs(
    String userId,
  ) async {
    final epoch = _epoch;
    final playlist = await _ownedLikedPlaylist(userId, epoch);
    if (epoch != _epoch) throw const MusicFailure('会话已更改，请重新操作');
    if (playlist == null) {
      return (ids: <String>{}, songs: const <String, Song>{});
    }

    final playlistId = playlist.id;
    final raw = await _playlistDetail(playlistId, weapi: true);
    if (epoch != _epoch) throw const MusicFailure('会话已更改，请重新操作');
    if (catalogId(raw['id']) != playlistId) {
      throw const MusicFailure('暂时无法获取喜欢的音乐');
    }
    final tracks = _playlistTracks(raw);
    return (
      ids: {for (final entry in tracks) entry.id},
      songs: {
        for (final entry in tracks)
          if (entry.track case final track?) entry.id: decodeSong(track),
      },
    );
  }

  @override
  Future<void> setSongLiked(String songId, bool liked) async {
    await _call(
      '/api/radio/like',
      data: {
        'alg': 'itembased',
        'trackId': songId,
        'like': '$liked',
        'time': '3',
      },
    );
  }

  void _checkPlaylistWrite({String? id, String? name}) {
    if (!_cookies.containsKey('MUSIC_U')) {
      throw const MusicFailure('请先登录网易云音乐');
    }
    if (id != null && (int.tryParse(id) ?? 0) <= 0) {
      throw const MusicFailure('歌单信息无效，请刷新重试');
    }
    if (name != null &&
        (name.trim().isEmpty || name.trim().runes.length > 40)) {
      throw const MusicFailure('请输入 1–40 字的歌单名称');
    }
  }

  Future<Json> _playlistWrite(String path, {required Json data}) async {
    final body = await _call(path, data: data);
    if (body['code'] != 200) {
      throw const MusicFailure('歌单操作结果未确认，请刷新歌单检查后再试');
    }
    return body;
  }

  @override
  Future<Playlist> createPlaylist(String name) async {
    _checkPlaylistWrite(name: name);
    final body = await _playlistWrite(
      '/api/playlist/create',
      data: {'name': name.trim(), 'privacy': '0', 'type': 'NORMAL'},
    );
    final raw = body['playlist'] is Json
        ? body['playlist'] as Json
        : <String, dynamic>{};
    final nestedId = '${raw['id'] ?? ''}';
    final id = (int.tryParse(nestedId) ?? 0) > 0
        ? nestedId
        : '${body['id'] ?? ''}';
    if ((int.tryParse(id) ?? 0) <= 0) {
      throw const MusicFailure('创建结果未确认，请刷新个人歌单检查后再试');
    }
    return decodePlaylist({
      ...raw,
      'id': id,
      'name': raw['name'] is String && (raw['name'] as String).isNotEmpty
          ? raw['name']
          : name.trim(),
    });
  }

  @override
  Future<void> renamePlaylist(String id, String name) async {
    _checkPlaylistWrite(id: id, name: name);
    await _playlistWrite(
      '/api/playlist/update/name',
      data: {'id': id, 'name': name.trim()},
    );
  }

  @override
  Future<void> deletePlaylist(String id) async {
    _checkPlaylistWrite(id: id);
    await _playlistWrite(
      '/api/playlist/remove',
      data: {
        'ids': jsonEncode([int.parse(id)]),
      },
    );
  }

  @override
  Future<void> changePlaylistSongs(
    String id,
    List<String> songIds, {
    required bool add,
  }) async {
    _checkPlaylistWrite(id: id);
    if (songIds.isEmpty ||
        songIds.length > 1000 ||
        songIds.any((id) => (int.tryParse(id) ?? 0) <= 0)) {
      throw const MusicFailure('歌曲列表无效，请刷新重试');
    }
    final epoch = _epoch;
    final ids = songIds.toSet().map(int.parse).toList();
    Future<Json> send(List<int> tracks) => _call(
      '/api/playlist/manipulate/tracks',
      data: {
        'op': add ? 'add' : 'del',
        'pid': id,
        'trackIds': jsonEncode(tracks),
        'imme': 'true',
      },
      acceptStatus: true,
    );
    var body = await send(ids);
    // Go's explicit 512 compatibility response requires the same IDs twice.
    if (body['code'] == 512) {
      if (epoch != _epoch) throw const MusicFailure('会话已更改，请重新操作');
      body = await send([...ids, ...ids]);
    }
    final code = body['code'];
    if (code == 200) return;
    if (code == 502 && add) throw const MusicFailure('歌曲已在歌单中', code: 502);
    if (code == 301 || code == 302) throw const MusicFailure('请登录网易云音乐后重试');
    throw MusicFailure(
      '${add ? '添加' : '移除'}歌曲失败${code is num ? '（服务码 ${code.toInt()}）' : ''}，请稍后重试',
      code: code is num ? code.toInt() : null,
    );
  }

  @override
  Future<void> setPlaylistSubscribed(String id, bool subscribed) async {
    _checkPlaylistWrite(id: id);
    await _playlistWrite(
      '/api/playlist/${subscribed ? 'subscribe' : 'unsubscribe'}',
      data: {'id': id},
    );
  }

  void _catalogId(String id) {
    if (catalogId(id).isEmpty) throw const MusicFailure('音乐目录信息无效，请刷新重试');
  }

  @override
  Future<ArtistPage> artist(String id) async {
    _catalogId(id);
    final body = await _call('/api/v1/artist/$id');
    final raw = body['artist'];
    if (raw is! Json || catalogId(raw['id']) != id) {
      throw const MusicFailure('暂时无法获取歌手信息');
    }
    final artist = ArtistProfile(
      id: id,
      name: raw['name'] as String? ?? '未知歌手',
      artwork: artworkUri(raw['picUrl'] ?? raw['img1v1Url']),
      portrait: artworkUri(raw['img1v1Url'] ?? raw['picUrl']),
      description: raw['briefDesc'] as String? ?? '',
      aliases: {
        if (raw['trans'] is String && (raw['trans'] as String).isNotEmpty)
          raw['trans'] as String,
        if (raw['alias'] is List)
          ...(raw['alias'] as List).whereType<String>().where(
            (s) => s.isNotEmpty,
          ),
      }.toList(),
      songCount: (raw['musicSize'] as num?)?.toInt() ?? 0,
      albumCount: (raw['albumSize'] as num?)?.toInt() ?? 0,
      followed: raw['followed'] == true,
    );
    return ArtistPage(artist, _catalogSongs(body['hotSongs']));
  }

  List<Song> _catalogSongs(dynamic raw) {
    if (raw is! List) throw const MusicFailure('暂时无法获取歌曲列表');
    final ids = <String>{};
    return [
      for (final row in raw.whereType<Json>())
        if (catalogId(row['id']).isNotEmpty && ids.add(catalogId(row['id'])))
          decodeSong(row),
    ];
  }

  @override
  Future<List<Song>> artistLatestSongs(String id) async {
    _catalogId(id);
    final epoch = _epoch;
    final body = await _call(
      '/api/v1/artist/songs',
      form: {'id': id, 'order': 'time', 'limit': '100', 'offset': '0'},
    );
    final raw = body['songs'];
    if (raw is! List) throw const MusicFailure('暂时无法获取最新歌曲');
    final ids = raw
        .whereType<Json>()
        .map((row) => catalogId(row['id']))
        .where((s) => s.isNotEmpty)
        .toSet()
        .take(100)
        .toList();
    if (epoch != _epoch) throw const MusicFailure('会话已更改，请重新操作');
    // Latest-song rows may use a legacy shape; detail metadata restores links and input order.
    final songs = await songDetails(ids);
    if (epoch != _epoch) throw const MusicFailure('会话已更改，请重新操作');
    return songs;
  }

  @override
  Future<AlbumListPage> artistAlbums(String id, {int offset = 0}) async {
    _catalogId(id);
    if (offset < 0) throw const MusicFailure('专辑分页信息无效');
    final body = await _call(
      '/api/artist/albums/$id',
      query: {'limit': 30, 'offset': offset},
    );
    final raw = body['hotAlbums'];
    if (raw is! List) throw const MusicFailure('暂时无法获取专辑列表');
    final seen = <String>{};
    final albums = [
      for (final row in raw.whereType<Json>())
        if (catalogId(row['id']).isNotEmpty && seen.add(catalogId(row['id'])))
          decodeAlbum(row),
    ];
    return AlbumListPage(
      albums,
      hasMore: body['more'] == true && raw.isNotEmpty,
      nextOffset: offset + raw.length,
    );
  }

  @override
  Future<AlbumPage> album(String id) async {
    _catalogId(id);
    final body = await _call('/api/v1/album/$id');
    final raw = body['album'];
    if (raw is! Json || catalogId(raw['id']) != id) {
      throw const MusicFailure('暂时无法获取专辑信息');
    }
    final album = decodeAlbum(raw);
    final songs = _catalogSongs(body['songs']);
    return AlbumPage(album, [
      for (final song in songs)
        Song(
          id: song.id,
          name: song.name,
          artist: song.artist.isEmpty
              ? album.artists.map((a) => a.name).join(' / ')
              : song.artist,
          album: song.album.isEmpty ? album.name : song.album,
          albumId: song.albumId.isEmpty ? album.id : song.albumId,
          artists: song.artists.isEmpty ? album.artists : song.artists,
          artwork: song.artwork ?? album.artwork,
          duration: song.duration,
        ),
    ]);
  }

  @override
  Future<void> followArtist(String id, bool follow) async {
    _catalogId(id);
    if (!_cookies.containsKey('MUSIC_U')) throw const MusicFailure('请先登录网易云音乐');
    // Go uses the web form here: native EAPI following is rejected with -460.
    final body = await _call(
      '/api/artist/${follow ? 'sub' : 'unsub'}',
      form: {'artistId': id, 'artistIds': '[$id]'},
    );
    if (body['code'] != 200) throw const MusicFailure('关注结果未确认，请刷新歌手页检查');
  }

  // Invalidate pending requests before deleting credentials.
  @override
  Future<void> logout() async {
    _epoch++;
    _refreshing = null;
    _playbackRetryAt = null;
    _playbackRestrictionCode = null;
    _qualityRetryAt = null;
    _qualityRestrictionCode = null;
    _cookies.clear();
    _scopeSeed = null;
    _refreshedAtMs = null;
    onPlaybackScopeChanged?.call(playbackScope);
    await _sessionWrite(_storage.clear);
  }

  @override
  void cancelLogin() {
    _epoch++;
    _refreshing = null;
    // Any in-flight keychain write finishes before restoring the active session.
    unawaited(
      _sessionWrite(
        () => _cookies.isEmpty
            ? _storage.clear()
            : _storage.write(
                jsonEncode(
                  _serializeSession(
                    _cookies,
                    scopeSeed: _scopeSeed,
                    refreshedAtMs: _refreshedAtMs,
                  ),
                ),
              ),
      ).catchError((Object _) {}),
    );
  }

  Future<void> _updateSession(
    List<String> headers,
    int epoch, {
    bool requireUser = false,
    bool trackingOnly = false,
    bool preserveScope = false,
  }) {
    if (headers.isEmpty && !requireUser) return Future.value();
    return _sessionWrite(() async {
      if (epoch != _epoch) return;
      final next = <String, String>{..._cookies};
      for (final raw in headers) {
        final pair = raw.split(';').first;
        final split = pair.indexOf('=');
        if (split <= 0) continue;
        final name = pair.substring(0, split).trim();
        final value = pair.substring(split + 1);
        if (trackingOnly && name != 'NMTID') continue;
        if (_cookieNames.contains(name) && _validCookie(value)) {
          next[name] = value;
        }
      }
      if (requireUser && !next.containsKey('MUSIC_U')) {
        throw const MusicFailure('登录凭据未返回，请刷新二维码重试');
      }
      if (!requireUser && mapEquals(next, _cookies)) return;
      final userChanged = next['MUSIC_U'] != _cookies['MUSIC_U'];
      final nextScopeSeed = !next.containsKey('MUSIC_U')
          ? null
          : preserveScope && userChanged
          ? (_scopeSeed ?? _cookies['MUSIC_U'])
          : userChanged
          ? null
          : _scopeSeed;
      final nextRefreshedAt =
          requireUser || (userChanged && next.containsKey('MUSIC_U'))
          ? _now().millisecondsSinceEpoch
          : _refreshedAtMs;
      try {
        await _storage.write(
          jsonEncode(
            _serializeSession(
              next,
              scopeSeed: nextScopeSeed,
              refreshedAtMs: nextRefreshedAt,
            ),
          ),
        );
      } catch (_) {
        throw const MusicFailure('无法安全保存会话，请检查设备存储后重试');
      }
      if (epoch != _epoch) return;
      final oldScope = playbackScope;
      _cookies
        ..clear()
        ..addAll(next);
      _scopeSeed = nextScopeSeed;
      _refreshedAtMs = nextRefreshedAt;
      if (oldScope != playbackScope) {
        onPlaybackScopeChanged?.call(playbackScope);
      }
      if (requireUser) {
        _playbackRetryAt = null;
        _playbackRestrictionCode = null;
        _qualityRetryAt = null;
        _qualityRestrictionCode = null;
      }
    });
  }

  Future<void> _sessionWrite(Future<void> Function() action) {
    final next = _sessionTail.then((_) => action());
    _sessionTail = next.catchError((Object _) {});
    return next;
  }

  static bool _validCookie(String value) =>
      value.isNotEmpty && !value.contains(RegExp(r'[\r\n;]'));
}
