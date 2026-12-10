// QQ Music adapter based on kanade's rust/src/qq protocol implementations.
import 'dart:async';
import 'dart:convert';
import 'dart:io' show Cookie;
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/audio_quality.dart';
import '../models/catalog.dart';
import '../models/charts.dart';
import '../models/music.dart';
import '../models/music_platform.dart';
import '../models/music_source.dart';
import '../models/radio.dart';
import '../storage/session_store.dart';
import 'qq_protocol.dart';
import 'qq_login_push.dart';
import 'qq_app_login_client.dart';

part 'qq_login.dart';
part 'qq_alternate_login.dart';
part 'qq_library.dart';
part 'qq_catalog.dart';

const qqUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/130.0.0.0 Safari/537.36';

class QqRepository extends _QqBase
    with _QqLogin, _QqAlternateLogin, _QqLibrary, _QqCatalog
    implements QqLoginMethods {
  QqRepository({
    super.client,
    super.storage,
    super.retryDelay,
    super.pushConnector,
    super.now,
  });
}

abstract class _QqBase implements PlatformRepository {
  _QqBase({
    Dio? client,
    this.pushConnector,
    SessionStore? storage,
    Future<void> Function(Duration)? retryDelay,
    DateTime Function()? now,
  }) : http =
           client ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 15),
               receiveTimeout: const Duration(seconds: 20),
             ),
           ),
       storage = storage ?? const SecureSessionStore(key: 'qqmusic.session'),
       retryDelay = retryDelay ?? Future<void>.delayed,
       now = now ?? DateTime.now;
  final Dio http;
  final QqPushConnector? pushConnector;
  final SessionStore storage;
  final Future<void> Function(Duration) retryDelay;
  final DateTime Function() now;
  QJson? _session;
  int _epoch = 0;
  Future<void> _sessionTail = Future.value();
  Future<bool>? _refreshing;
  String _guid = List.generate(10, (_) => Random.secure().nextInt(10)).join();
  String _desktopGuid = List.generate(
    32,
    (_) => Random.secure().nextInt(16).toRadixString(16),
  ).join().toUpperCase();
  final _tracks = <String, QJson>{};
  final _directories = <String, QJson>{};
  final _commentCursors = <String, String>{};
  @override
  MusicPlatform get platform => MusicPlatform.qq;
  @override
  void Function(String scope)? onPlaybackScopeChanged;
  String get _uin => qtext(_session?['uin']);
  String get _musicKey => qtext(_session?['musickey']);
  String get _refreshKey => qtext(_session?['refresh_key']);
  String get _scopeKey {
    final saved = qtext(_session?['scopeKey']);
    return saved.isNotEmpty ? saved : _musicKey;
  }

  @override
  String get playbackScope => _session == null
      ? 'qq:guest'
      : 'qq:${sha256.convert(utf8.encode(_scopeKey))}';

  Future<bool> _refreshSession(int epoch);

  @override
  Future<void> initialize() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final guid = prefs.getString('qqmusic.guid');
      final desktop = prefs.getString('qqmusic.desktopGuid');
      if (guid != null && RegExp(r'^\d{10}$').hasMatch(guid)) {
        _guid = guid;
      } else {
        await prefs.setString('qqmusic.guid', _guid);
      }
      if (desktop != null && RegExp(r'^[A-F0-9]{32}$').hasMatch(desktop)) {
        _desktopGuid = desktop;
      } else {
        await prefs.setString('qqmusic.desktopGuid', _desktopGuid);
      }
    } catch (_) {
      // Optional device IDs can be ephemeral when preference storage is unavailable.
    }
    final saved = await storage.read();
    if (saved == null) return;
    try {
      final value = qmap(jsonDecode(saved));
      if (!RegExp(r'^\d+$').hasMatch(qtext(value['uin'])) ||
          !_validCredential(qtext(value['musickey']))) {
        throw const FormatException();
      }
      _session = value;
    } on FormatException {
      await storage.clear();
    }
  }

  bool _validCredential(String value) =>
      value.isNotEmpty && !value.contains(RegExp(r'[;\r\n]'));
  void _check(int epoch) {
    if (epoch != _epoch) throw const MusicFailure('会话已更改，请重新操作');
  }

  void _requireLogin() {
    if (_session == null) throw const MusicFailure('请先登录 QQ 音乐');
  }

  String get _cookie =>
      'uin=$_uin; qqmusic_uin=$_uin; qqmusic_key=$_musicKey; qm_keyst=$_musicKey; tmeLoginType=${_session?['loginType'] ?? 2}';

  /// GET alone retries transient transport/server errors; POST is always once.
  Future<Response<dynamic>> _get(
    String url, {
    QJson? query,
    Options? options,
  }) async {
    final epoch = _epoch;
    for (var attempt = 0; ; attempt++) {
      _check(epoch);
      try {
        final response = await http.get<dynamic>(
          url,
          queryParameters: query,
          options:
              options ??
              Options(
                responseType: ResponseType.plain,
                headers: {
                  'User-Agent': qqUserAgent,
                  'Referer': 'https://y.qq.com/',
                  if (_session != null) 'Cookie': _cookie,
                },
              ),
        );
        _check(epoch);
        return response;
      } on DioException catch (e) {
        _check(epoch);
        final retryable =
            [408, 425, 500, 502, 503, 504].contains(e.response?.statusCode) ||
            [
              DioExceptionType.connectionError,
              DioExceptionType.connectionTimeout,
              DioExceptionType.receiveTimeout,
              DioExceptionType.sendTimeout,
            ].contains(e.type);
        if (attempt >= 2 || !retryable) {
          throw const MusicFailure('QQ 音乐网络连接失败，请重试');
        }
        await retryDelay(Duration(milliseconds: attempt == 0 ? 250 : 750));
      }
    }
  }

  Future<QJson> _cgi(
    String path,
    QJson query, {
    bool allowRefresh = true,
  }) async {
    final epoch = _epoch;
    final body = qqJson(
      (await _get(
        'https://c.y.qq.com/$path',
        query: {'format': 'json', ...query},
      )).data,
    );
    if (body.containsKey('code') && qnum(body['code']) != 0) {
      final code = qnum(body['code']);
      if (allowRefresh &&
          (code == 1000 || code == 2000) &&
          _session != null &&
          _refreshKey.isNotEmpty) {
        if (await _refreshSession(epoch)) {
          _check(epoch);
          return _cgi(path, query, allowRefresh: false);
        }
      }
      _error(code);
    }
    return body;
  }

  Never _error(int code) => throw MusicFailure(
    code == 1000 || code == 2000 ? 'QQ 音乐登录状态已失效，请重新登录' : 'QQ 音乐请求失败（$code）',
    code: code,
  );

  Future<QJson> _call(
    String module,
    String method,
    QJson param, {
    bool desktop = false,
    bool private = false,
    bool mobileWrite = false,
    bool anonymous = false,
    bool allowRefresh = true,
    QJson extraComm = const {},
    int? epoch,
  }) async {
    final requestEpoch = epoch ?? _epoch;
    _check(requestEpoch);
    if (private || mobileWrite) _requireLogin();
    final key = private
        ? '$module.$method'
        : desktop
        ? module
        : 'req_0';
    final comm = <String, dynamic>{
      'ct': desktop || private ? '19' : 11,
      'cv': desktop || private
          ? '2276'
          : mobileWrite
          ? 14090008
          : 13020508,
      if (desktop || private) ...{
        '_channelid': '20',
        '_os_version': '6.2.9200-2',
        'patch': '118',
        'guid': _desktopGuid,
      } else ...{
        'v': mobileWrite ? 14090008 : 13020508,
        'format': 'json',
        'inCharset': 'utf-8',
        'outCharset': 'utf-8',
        'uid': _guid,
      },
      'tmeAppID': 'qqmusic',
      if (mobileWrite) 'chid': '10003505',
      if (_session != null && !anonymous) ...{
        if (desktop || private) 'uin': _uin else 'qq': _uin,
        'authst': _musicKey,
        'tmeLoginType': desktop || private
            ? _session!['loginType']
            : '${_session!['loginType']}',
      },
      ...extraComm,
    };
    final body = jsonEncode({
      'comm': comm,
      key: {'module': module, 'method': method, 'param': param},
    });
    final url = desktop || private
        ? 'https://u6.y.qq.com/cgi-bin/musicu.fcg'
        : mobileWrite
        ? 'https://u.y.qq.com/cgi-bin/musicu.fcg'
        : 'https://u.y.qq.com/cgi-bin/musics.fcg';
    try {
      final response = await http.post<dynamic>(
        url,
        queryParameters: desktop || private || mobileWrite
            ? null
            : {'sign': qqSign(body)},
        data: body,
        options: Options(
          responseType: ResponseType.plain,
          contentType: desktop || private
              ? Headers.formUrlEncodedContentType
              : Headers.jsonContentType,
          headers: {
            'User-Agent': mobileWrite
                ? 'QQMusic 14090008(android 10)'
                : desktop || private
                ? 'Mozilla/5.0 (compatible; MSIE 9.0; Windows NT 6.1; WOW64; Trident/5.0)'
                : qqUserAgent,
            if (desktop || private) 'Accept': '*/*',
            if (desktop || private) 'Accept-Language': 'zh-CN',
            'Referer': 'https://y.qq.com/',
            'Origin': 'https://y.qq.com',
            if (_session != null && !anonymous) 'Cookie': _cookie,
          },
        ),
      );
      _check(requestEpoch);
      final result = qqJson(response.data);
      final topCode = result.containsKey('code') ? qnum(result['code']) : -1;
      if (topCode != 0) {
        if (allowRefresh &&
            !anonymous &&
            (topCode == 1000 || topCode == 2000) &&
            _session != null &&
            _refreshKey.isNotEmpty) {
          if (await _refreshSession(requestEpoch)) {
            _check(requestEpoch);
            return await _call(
              module,
              method,
              param,
              desktop: desktop,
              private: private,
              mobileWrite: mobileWrite,
              anonymous: anonymous,
              allowRefresh: false,
              extraComm: extraComm,
              epoch: requestEpoch,
            );
          }
        }
        _error(topCode);
      }
      final req = qmap(result[key]);
      final reqCode = req.containsKey('code') ? qnum(req['code']) : -1;
      if (reqCode != 0) {
        if (allowRefresh &&
            !anonymous &&
            (reqCode == 1000 || reqCode == 2000) &&
            _session != null &&
            _refreshKey.isNotEmpty) {
          if (await _refreshSession(requestEpoch)) {
            _check(requestEpoch);
            return await _call(
              module,
              method,
              param,
              desktop: desktop,
              private: private,
              mobileWrite: mobileWrite,
              anonymous: anonymous,
              allowRefresh: false,
              extraComm: extraComm,
              epoch: requestEpoch,
            );
          }
        }
        _error(reqCode);
      }
      if (req['data'] is! QJson) throw const MusicFailure('QQ 音乐返回数据不完整');
      return qmap(req['data']);
    } on DioException {
      throw const MusicFailure('QQ 音乐网络连接失败，请重试');
    }
  }

  QJson get _webkit => {
    'ct': 20,
    'cv': 2276,
    'platform': 'wk_v17',
    'uin': _uin.isEmpty ? '0' : _uin,
    'g_tk': qqHash33(_musicKey),
    'g_tk_new_20200303': qqHash33(_musicKey),
    'needNewCode': 1,
    'notice': 0,
  };

  List<Song> _songs(dynamic raw) => [
    for (final row in qrows(raw))
      if (_remember(row) case final Song song) song,
  ];
  Song? _remember(QJson row) {
    final song = decodeQqSong(row);
    if (song != null) {
      if (_tracks.length >= 2000) _tracks.remove(_tracks.keys.first);
      _tracks[song.id] = row['songInfo'] is QJson
          ? qmap(row['songInfo'])
          : row['data'] is QJson
          ? qmap(row['data'])
          : row;
    }
    return song;
  }

  @override
  Future<SearchPage> search(
    String query, {
    SearchCategory category = SearchCategory.songs,
    int offset = 0,
  }) async {
    if (offset < 0) throw const MusicFailure('搜索分页无效');
    if (_session == null && category == SearchCategory.songs) {
      final response = await _cgi('soso/fcgi-bin/client_search_cp', {
        'w': query,
        'p': offset ~/ 30 + 1,
        'n': 30,
      });
      final data = qmap(qmap(response['data'])['song']);
      final rows = qrows(data['list']);
      return SearchPage(
        songs: _songs(rows),
        total: qnum(data['totalnum']),
        rawCount: rows.length,
      );
    }
    final (type, place, group) = switch (category) {
      SearchCategory.songs => (0, 'txt.newclient.top', 'song'),
      SearchCategory.artists => (1, 'sizer.newclient.singer', 'singer'),
      SearchCategory.albums => (2, 'sizer.newclient.album', 'album'),
      SearchCategory.playlists => (3, 'sizer.newclient.playlist', 'songlist'),
      SearchCategory.users => (8, 'sizer.newclient.users', 'user'),
    };
    final data = await _call(
      'music.search.SearchCgiService',
      'DoSearchForQQMusicDesktop',
      {
        'query': query,
        'search_type': type,
        'num_per_page': 30,
        'page_num': offset ~/ 30 + 1,
        'remoteplace': place,
        'searchid': DateTime.now().microsecondsSinceEpoch.toString(),
        'grp': 1,
      },
      desktop: true,
    );
    final rows = qrows(qmap(qmap(data['body'])[group])['list']);
    final total = qnum(qmap(data['meta'])['sum']);
    return SearchPage(
      total: total,
      rawCount: rows.length,
      songs: category == SearchCategory.songs ? _songs(rows) : [],
      artists: category == SearchCategory.artists
          ? [
              for (final r in rows)
                if (qtext(r['singerMID']).isNotEmpty)
                  SearchArtist(
                    id: qqId(r['singerMID']),
                    name: qtext(r['singerName']),
                    artwork: qqSingerCover(qtext(r['singerMID'])),
                  ),
            ]
          : [],
      albums: category == SearchCategory.albums
          ? [
              for (final r in rows)
                if (qtext(r['albumMID']).isNotEmpty)
                  SearchAlbum(
                    id: qqId(r['albumMID']),
                    name: qtext(r['albumName']),
                    artwork: qqAlbumCover(qtext(r['albumMID'])),
                    artist: qtext(r['singerName']),
                  ),
            ]
          : [],
      playlists: category == SearchCategory.playlists
          ? [
              for (final r in rows)
                if (qnum(r['dissid']) > 0)
                  Playlist(
                    id: qqId(r['dissid']),
                    name: qtext(r['dissname']),
                    artwork: quri(r['imgurl']),
                    creator: qtext(qmap(r['creator'])['name']),
                    count: qnum(r['song_count']),
                    playCount: qnum(r['listennum']),
                  ),
            ]
          : [],
      users: category == SearchCategory.users
          ? [
              for (final r in rows)
                if (qtext(r['encrypt_uin']).isNotEmpty)
                  Profile(
                    qqId(r['encrypt_uin']),
                    qtext(r['title']),
                    quri(r['pic']),
                  ),
            ]
          : [],
    );
  }

  @override
  Future<SourceTrack> sourceTrack(String songId) async {
    final epoch = _epoch;
    if (!_tracks.containsKey(songId)) await songDetails([songId]);
    _check(epoch);
    final track = _tracks[songId];
    if (track == null) throw const MusicFailure('QQ 音乐歌曲信息暂不可用');
    final mid = qfirst(track, ['mid', 'songmid']);
    if (mid.isEmpty) throw const MusicFailure('QQ 音乐歌曲标识缺失');
    return SourceTrack(
      id: qqRaw(songId),
      mid: mid,
      mediaMid: qtext(qmap(track['file'])['media_mid']),
    );
  }

  @override
  Future<List<Song>> songDetails(List<String> ids) async {
    if (ids.isEmpty) return [];
    final raw = ids.map(qqRaw).map(int.parse).toList();
    final data = await _call(
      'music.trackInfo.UniformRuleCtrl',
      'CgiGetTrackInfo',
      {'ids': raw, 'types': List.filled(raw.length, 0)},
    );
    final songs = _songs(data['tracks']);
    final byId = {for (final song in songs) song.id: song};
    return [
      for (final id in ids)
        if (byId[id] case final Song song) song,
    ];
  }

  @override
  Future<StreamSource> stream(
    String songId, {
    AudioQuality quality = AudioQuality.exhigh,
  }) async {
    final epoch = _epoch;
    if (!_tracks.containsKey(songId)) await songDetails([songId]);
    _check(epoch);
    final track = _tracks[songId];
    if (track == null) throw const MusicFailure('QQ 音乐歌曲暂不可用');
    final mid = qfirst(track, ['mid', 'songmid']);
    final media = qtext(qmap(track['file'])['media_mid']);
    final mediaMid = media.isEmpty
        ? qfirst(track, ['media_mid', 'strMediaMid', 'mid', 'songmid'])
        : media;
    final (prefix, ext) = switch (quality) {
      AudioQuality.standard => ('M500', 'mp3'),
      AudioQuality.higher => ('C600', 'm4a'),
      AudioQuality.exhigh => ('M800', 'mp3'),
      AudioQuality.lossless => ('F000', 'flac'),
      AudioQuality.hires => ('RS01', 'flac'),
      _ => throw const MusicFailure('QQ 音乐暂不支持此音效，请选择普通音质'),
    };
    final data = await _call('music.vkey.GetVkey', 'UrlGetVkey', {
      'guid': _session == null ? _guid : _desktopGuid,
      'songmid': [mid],
      'songtype': [0],
      'uin': _uin.isEmpty ? '0' : _uin,
      'loginflag': 1,
      'platform': '20',
      'filename': ['$prefix$mediaMid$mediaMid.$ext'],
      if (_session != null) 'ctx': 0,
    }, desktop: _session != null);
    final items = qrows(data['midurlinfo']);
    if (items.isEmpty ||
        qtext(items.first['purl']).isEmpty ||
        qtext(items.first['ekey']).isNotEmpty ||
        qnum(items.first['is_trial']) != 0) {
      throw const MusicFailure('当前 QQ 音乐账号无法播放此音质');
    }
    final bases = data['sip'] is List
        ? (data['sip'] as List).map(qtext).toList()
        : <String>[];
    final base = bases.firstWhere(
      (s) => s.startsWith('https://'),
      orElse: () => 'https://isure.stream.qqmusic.qq.com/',
    );
    final uri = quri(
      Uri.parse(base).resolve(qtext(items.first['purl'])).toString(),
    );
    if (uri == null) throw const MusicFailure('QQ 音乐音源地址无效');
    return StreamSource(uri, quality.level, format: ext);
  }

  @override
  Future<SongLyrics> lyrics(String songId) async {
    final epoch = _epoch;
    if (!_tracks.containsKey(songId)) await songDetails([songId]);
    _check(epoch);
    final data = await _call(
      'music.musichallSong.PlayLyricInfo',
      'GetPlayLyricInfo',
      {
        'songMID': qfirst(_tracks[songId] ?? {}, ['mid', 'songmid']),
        'songID': int.parse(qqRaw(songId)),
        'trans': 1,
        'roma': 0,
        'crypt': 0,
        'qrc': 0,
      },
    );
    final value = qtext(data['lyric']);
    try {
      return SongLyrics(lrc: utf8.decode(base64Decode(value)));
    } on FormatException {
      return SongLyrics(lrc: value);
    }
  }

  @override
  Future<PlaylistPage> playlist(String id, {int offset = 0}) async {
    if (id.startsWith('qq:chart-')) return _chartDetail(id, offset);
    final data = await _playlistInfo(id, offset: offset);
    final dir = qmap(data['dirinfo']);
    final songs = _songs(data['songlist']);
    final total = qnum(dir['songnum']);
    return PlaylistPage(
      Playlist(
        id: id,
        name: qtext(dir['title']),
        artwork: quri(dir['picurl']),
        description: qtext(dir['desc']),
        creator: qtext(qmap(dir['creator'])['nick']),
        creatorId: _directories.containsKey(id) ? qqId(_uin) : '',
        specialType: qnum(_directories[id]?['dirid']) == 201 ? 5 : 0,
        count: total,
      ),
      songs,
      total: total > 0 ? total : offset + songs.length,
    );
  }

  Future<QJson> _playlistInfo(String id, {int offset = 0, int limit = 100}) =>
      _call('music.srfDissInfo.aiDissInfo', 'uniform_get_Dissinfo', {
        'disstid': int.parse(qqRaw(id)),
        'enc_host_uin': '',
        'tag': 1,
        'userinfo': 1,
        'song_begin': offset,
        'song_num': limit,
        'onlysonglist': 0,
        'orderlist': 1,
      });

  @override
  Future<List<MusicChart>> charts() async {
    final data = await _call('musicToplist.ToplistInfoServer', 'GetAll', {});
    return [
      for (final g in qrows(data['group']))
        for (final t in qrows(g['toplist']))
          if (qnum(t['topId']) > 0)
            MusicChart(
              Playlist(
                id: 'qq:chart-${t['topId']}',
                name: qtext(t['title']),
                artwork: quri(
                  qfirst(t, ['frontPicUrl', 'headPicUrl', 'mbFrontPicUrl']),
                ),
                updateFrequency: qtext(t['period']),
              ),
              preview: [
                for (final s in qrows(t['song']).take(3))
                  ChartTrack(qtext(s['title']), qtext(s['singerName'])),
              ],
            ),
    ];
  }

  Future<PlaylistPage> _chartDetail(String id, int offset) async {
    final topId = int.tryParse(id.substring('qq:chart-'.length));
    if (topId == null || offset < 0) throw const MusicFailure('QQ 排行榜参数无效');
    final data = await _call('musicToplist.ToplistInfoServer', 'GetDetail', {
      'topId': topId,
      'offset': offset,
      'num': 100,
      'period': '',
    });
    final info = qmap(data['data']);
    final songs = _songs(data['songInfoList']);
    return PlaylistPage(
      Playlist(
        id: id,
        name: qtext(info['title']),
        artwork: quri(qfirst(info, ['frontPicUrl', 'headPicUrl'])),
        description: qtext(info['intro']),
      ),
      songs,
      total: qnum(info['totalNum']) > 0
          ? qnum(info['totalNum'])
          : offset + songs.length,
    );
  }

  @override
  Future<DiscoverFeed> discover({bool personalized = false}) async {
    final epoch = _epoch;
    final errors = <DiscoverSection, String>{};
    final recommended = <Playlist>[], featured = <Playlist>[];
    var daily = <Song>[];
    var chartsList = <Playlist>[];
    try {
      final data = await _call(
        'music.recommend.RecommendFeed',
        'get_recommend_feed',
        {
          'direction': 0,
          'page': 1,
          's_num': 0,
          'v_cache': [],
          'v_uniq': [],
          'ext': {'is_20_style': '1', 'has_login': personalized ? '1' : '0'},
        },
        extraComm: {'cv': '20090808', 'v': '20090808', 'chid': '73387'},
      );
      final ids = <String>[];
      for (final shelf in qrows(data['v_shelf'])) {
        for (final niche in qrows(shelf['v_niche'])) {
          for (final card in qrows(niche['v_card'])) {
            if (qnum(card['type']) == 200 && qnum(card['id']) > 0) {
              ids.add(qqId(card['id']));
            }
            if (qnum(card['type']) == 500 && qnum(card['id']) > 0) {
              recommended.add(
                Playlist(
                  id: qqId(card['id']),
                  name: qtext(card['title']),
                  artwork: quri(card['cover']),
                  creator: qtext(card['subtitle']),
                  playCount: qnum(card['cnt']),
                ),
              );
            }
          }
        }
      }
      if (ids.isNotEmpty) {
        daily = await songDetails(ids.toSet().take(100).toList());
      }
      if (personalized && daily.isEmpty) {
        daily = await personalFm(RadioMode.recommended);
      }
      featured.addAll(recommended.skip(6));
    } on MusicFailure catch (e) {
      errors[DiscoverSection.recommended] = e.message;
    }
    _check(epoch);
    try {
      chartsList = (await charts()).map((c) => c.playlist).take(8).toList();
    } on MusicFailure catch (e) {
      errors[DiscoverSection.charts] = e.message;
    }
    _check(epoch);
    return DiscoverFeed(
      dailySongs: daily,
      recommendedPlaylists: recommended.take(6).toList(),
      featuredPlaylists: featured,
      charts: chartsList,
      errors: errors,
      personalized: personalized,
    );
  }

  @override
  Future<List<Song>> personalFm(RadioMode mode) async {
    _requireLogin();
    if (mode != RadioMode.recommended) {
      throw const MusicFailure('QQ 音乐提供猜你喜欢，请选择推荐模式');
    }
    final data = await _call(
      'music.radioProxy.MbTrackRadioSvr',
      'get_radio_track',
      {'id': 99, 'num': 5, 'from': 0, 'scene': 0, 'song_ids': []},
      extraComm: _webkit,
    );
    return _songs(data['tracks']);
  }

  @override
  Future<List<Song>> heartSongs({
    required String songId,
    required String startSongId,
    required String playlistId,
  }) async {
    _requireLogin();
    final data = await _call(
      'music.recommend.TrackRelationServer',
      'GetRadarSong',
      {
        'Page': 1,
        'ReqType': 0,
        'FavSongs': [],
        'EntranceSongs': [int.parse(qqRaw(songId))],
      },
      extraComm: _webkit,
    );
    return _songs([for (final r in qrows(data['VecSongs'])) r['Track']]);
  }

  @override
  Future<void> trashFm(String songId) async =>
      throw const MusicFailure('QQ 音乐暂不提供不喜欢操作');
}
