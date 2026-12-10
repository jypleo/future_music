import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import '../../models/audio_quality.dart';
import '../../models/catalog.dart';
import '../../models/charts.dart';
import '../../models/music.dart';
import '../../models/music_platform.dart';
import '../../models/music_source.dart';
import '../../models/radio.dart';
import '../../models/soda_discover.dart';
import '../../storage/session_store.dart';
import 'soda_crypto.dart';
import 'soda_login.dart';
import 'soda_lyrics.dart';
import 'soda_parser.dart';
import 'soda_protocol.dart';
import 'soda_second_verify.dart';
import 'soda_signer.dart';

/// 汽水音乐平台完整仓库实现。
///
/// 统一实现 `PlatformRepository`、`SodaCookieLogin`、`SodaDiscoverRepository`：
/// - 登录态与二维码设备身份独立持久化在 `soda.session`；
/// - 登录/登出通过 `_epoch` 世代校验与 `_sessionTail` 串行队列隔离；
/// - 所有实体 ID 在协议边界统一添加 `soda:` 命名空间前缀。
class SodaRepository
    implements
        PlatformRepository,
        SodaCookieLogin,
        SodaDiscoverRepository,
        SodaSecondVerifyProvider {
  SodaRepository({
    SessionStore? sessionStore,
    SodaSignerConfig? signerConfig,
    Dio? dio,
    SodaProtocolClient? protocol,
    SodaQrLoginClient? qrLogin,
    Future<Directory> Function()? cacheDirectoryProvider,
  }) : _sessionStore =
           sessionStore ?? const SecureSessionStore(key: 'soda.session'),
       _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 12),
               sendTimeout: const Duration(seconds: 12),
               receiveTimeout: const Duration(seconds: 25),
             ),
           ),
       _cacheDirectoryProvider =
           cacheDirectoryProvider ?? getTemporaryDirectory {
    _protocol =
        protocol ?? SodaProtocolClient(dio: _dio, signerConfig: signerConfig);
    _qrLogin = qrLogin ?? SodaQrLoginClient(dio: _dio);
  }

  final SessionStore _sessionStore;
  final Dio _dio;
  late final SodaProtocolClient _protocol;
  late final SodaQrLoginClient _qrLogin;
  final Future<Directory> Function() _cacheDirectoryProvider;

  SodaSignerConfig get signerConfig => _protocol.signerConfig;

  SodaQrDevice _qrDevice = SodaQrDevice.generate();
  Profile? _cachedProfile;
  int _epoch = 0;
  int _mixSessionCount = 0;
  Future<void> _sessionTail = Future.value();
  void Function(String scope)? _onPlaybackScopeChanged;

  @override
  MusicPlatform get platform => MusicPlatform.soda;

  @override
  set onPlaybackScopeChanged(void Function(String scope)? callback) =>
      _onPlaybackScopeChanged = callback;

  @override
  String get playbackScope {
    if (!_protocol.hasSession) return 'soda:guest';
    final seed =
        _protocol.cookies['sessionid'] ??
        _protocol.cookies['sessionid_ss'] ??
        _protocol.cookies['sid_tt'] ??
        _protocol.cookieHeader;
    final digest = sha256.convert(utf8.encode(seed)).toString();
    return 'soda:${digest.substring(0, 16)}';
  }

  void _checkEpoch(int epoch) {
    if (epoch != _epoch) {
      throw const MusicFailure('登录状态已变化，请重试');
    }
  }

  Future<T> _serializeSession<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _sessionTail = _sessionTail.then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stack) {
        completer.completeError(error, stack);
      }
    });
    return completer.future;
  }

  @override
  Future<void> initialize() async {
    await _protocol.signerConfig.initialize();
    final raw = await _sessionStore.read();
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        final data = jsonDecode(raw);
        if (data is Map) {
          final parsedDevice = SodaQrDevice.fromJson(data['qrDevice']);
          if (parsedDevice != null) {
            _qrDevice = parsedDevice;
          }
          final cookieStr = (data['cookie'] as String? ?? '').trim();
          if (cookieStr.isNotEmpty) {
            _protocol.cookies = parseCookieHeader(cookieStr);
          }
          final p = asMap(data['profile']);
          if (p != null) {
            final pid = asString(p['id']);
            final pname = asString(p['name']);
            if (pid.isNotEmpty && pname.isNotEmpty) {
              _cachedProfile = Profile(
                pid,
                pname,
                Uri.tryParse(asString(p['artwork'])),
              );
            }
          }
        }
      } catch (_) {
        // 损坏的会话忽略并以游客态启动。
      }
    }
    _protocol.deviceId = _qrDevice.deviceId;
    _protocol.iid = _qrDevice.installId;
    _protocol.fp = _qrDevice.deviceId;
  }

  Future<void> _persistSession() async {
    await _sessionStore.write(
      jsonEncode({
        'qrDevice': _qrDevice.toJson(),
        'cookie': _protocol.cookieHeader,
        if (_cachedProfile != null)
          'profile': {
            'id': _cachedProfile!.id,
            'name': _cachedProfile!.name,
            'artwork': _cachedProfile!.artwork?.toString() ?? '',
          },
      }),
    );
  }

  @override
  Future<Profile?> account() async {
    final epoch = _epoch;
    if (!_protocol.hasSession) return null;
    try {
      final json = await _protocol.pcGetJson('/luna/pc/me');
      _checkEpoch(epoch);
      final myInfo = asMap(
        json['my_info'] ?? json['user_info'] ?? json['data'],
      );
      if (myInfo == null) return _cachedProfile;
      final rawId = asString(myInfo['id'] ?? myInfo['user_id']);
      final nickname = asString(myInfo['nickname'] ?? myInfo['name']);
      if (rawId.isEmpty) return _cachedProfile;
      final avatar =
          buildSodaImageUrl(myInfo['larger_avatar_url']) ??
          buildSodaImageUrl(myInfo['avatar_url']) ??
          buildSodaImageUrl(myInfo['url_avatar']);
      final profile = Profile(
        sodaId(rawId),
        nickname.isEmpty ? '汽水用户' : nickname,
        avatar,
      );
      _cachedProfile = profile;
      await _persistSession();
      return profile;
    } catch (_) {
      if (epoch != _epoch) return null;
      return _cachedProfile;
    }
  }

  @override
  Future<LoginQr> createLoginQr() => _qrLogin.createQr(_qrDevice);

  @override
  Future<int> pollLoginQr(String key) {
    final epoch = _epoch;
    return _qrLogin.pollQr(
      key,
      onConfirmed: (cookies) => _serializeSession(() async {
        if (epoch != _epoch) return;
        _protocol.cookies = cookies;
        _cachedProfile = null;
        _epoch++;
        await _persistSession();
        _onPlaybackScopeChanged?.call(playbackScope);
      }),
    );
  }

  @override
  void cancelLogin() => _qrLogin.cancelAll();

  @override
  Uri? pendingSecondVerifyUrl(String key) =>
      _qrLogin.pendingSecondVerifyUrl(key);

  /// 通过官方客户端导出的 Cookie 直接登录（支持 2046 二次验证兜底）。
  @override
  Future<Profile> loginWithCookie(String cookie) => _serializeSession(() async {
    final parsed = parseCookieHeader(cookie);
    if (parsed.isEmpty ||
        ((parsed['sessionid']?.isEmpty ?? true) &&
            (parsed['sessionid_ss']?.isEmpty ?? true) &&
            (parsed['sid_tt']?.isEmpty ?? true))) {
      throw const MusicFailure(
        'Cookie 无效：请包含 sessionid、sessionid_ss 或 sid_tt 字段',
      );
    }
    final previousCookies = Map<String, String>.from(_protocol.cookies);
    final previousProfile = _cachedProfile;
    _protocol.cookies = parsed;
    _cachedProfile = null;
    try {
      final json = await _protocol.pcGetJson('/luna/pc/me');
      final myInfo = asMap(
        json['my_info'] ?? json['user_info'] ?? json['data'],
      );
      final rawId = asString(myInfo?['id'] ?? myInfo?['user_id']);
      if (rawId.isEmpty) {
        throw const MusicFailure('未能验证该 Cookie，请确认登录未过期并已开启签名服务');
      }
      final nickname = asString(myInfo?['nickname'] ?? myInfo?['name']);
      final avatar =
          buildSodaImageUrl(myInfo?['larger_avatar_url']) ??
          buildSodaImageUrl(myInfo?['avatar_url']) ??
          buildSodaImageUrl(myInfo?['url_avatar']);
      final profile = Profile(
        sodaId(rawId),
        nickname.isEmpty ? '汽水用户' : nickname,
        avatar,
      );
      _cachedProfile = profile;
      _epoch++;
      await _persistSession();
      _onPlaybackScopeChanged?.call(playbackScope);
      return profile;
    } catch (error) {
      _protocol.cookies = previousCookies;
      _cachedProfile = previousProfile;
      if (error is MusicFailure) rethrow;
      throw const MusicFailure('Cookie 验证失败，请检查网络与签名服务');
    }
  });

  @override
  Future<void> logout() => _serializeSession(() async {
    _qrLogin.cancelAll();
    _protocol.cookies = {};
    _cachedProfile = null;
    _epoch++;
    await _persistSession();
    _onPlaybackScopeChanged?.call(playbackScope);
  });

  // ---------------------------------------------------------------------------
  // 发现页、常用听歌模式与探索卡片（参考 sodam-main）
  // ---------------------------------------------------------------------------

  @override
  Future<DiscoverFeed> discover({bool personalized = false}) async {
    final epoch = _epoch;
    final errors = <DiscoverSection, String>{};
    var dailySongs = const <Song>[];
    var recommendedPlaylists = const <Playlist>[];
    var featuredPlaylists = const <Playlist>[];
    var charts = const <Playlist>[];

    // 1. 推荐歌曲流（/luna/pc/feed/song-tab）
    try {
      dailySongs = await _fetchSongTab();
    } catch (e) {
      errors[DiscoverSection.daily] = e is MusicFailure
          ? e.message
          : '推荐歌曲加载失败';
    }
    _checkEpoch(epoch);

    // 2. 探索页首屏歌单（/luna/pc/discover）
    try {
      final page = await fetchSodaDiscoverCards();
      featuredPlaylists = [
        for (final card in page.cards)
          if (!card.isRadio)
            Playlist(
              id: card.id,
              name: card.title,
              artwork: card.artwork,
              count: card.trackCount,
            ),
      ];
      charts = featuredPlaylists.take(4).toList();
    } catch (e) {
      errors[DiscoverSection.featured] = e is MusicFailure
          ? e.message
          : '探索歌单加载失败';
    }
    _checkEpoch(epoch);

    // 3. 登录态下的推荐歌单（/luna/me/playlist/recommend）
    final isLoggedIn = personalized && _protocol.hasSession;
    if (isLoggedIn) {
      try {
        final json = await _protocol.pcGetJson('/luna/me/playlist/recommend');
        recommendedPlaylists = [
          for (final item in asList(json['playlists'] ?? json['data']))
            ?parseSodaPlaylist(item),
        ];
      } catch (e) {
        errors[DiscoverSection.recommended] = e is MusicFailure
            ? e.message
            : '推荐歌单加载失败';
      }
    }

    return DiscoverFeed(
      dailySongs: dailySongs,
      recommendedPlaylists: recommendedPlaylists,
      charts: charts,
      featuredPlaylists: featuredPlaylists,
      personalized: isLoggedIn,
      errors: errors,
    );
  }

  @override
  Future<List<SodaSceneMode>> fetchSodaScenes() async {
    try {
      final json = await _protocol.pcPostJson('/luna/pc/feed/mode', const {});
      return parseSodaFeedModes(json);
    } catch (_) {
      // 接口失败时兜底返回本地常用模式（熟悉/新鲜模式），确保首页不白屏。
      return defaultLocalSodaScenes;
    }
  }

  @override
  Future<SodaDiscoverCardPage> fetchSodaDiscoverCards() async {
    final json = await _protocol.pcPostJson('/luna/pc/discover', const {});
    return parseSodaDiscoverCards(json);
  }

  @override
  Future<SodaDiscoverCardPage> fetchSodaDiscoverCardsMore(
    List<String> exposedRadioIds,
  ) async {
    final json = await _protocol.pcPostJson('/luna/pc/discover/mix', {
      'block_type': 'discover_playlist_mix',
      'sub_channel_id': -2,
      'exposure_radio_list': exposedRadioIds,
    });
    return parseSodaDiscoverCards(json);
  }

  @override
  Future<List<Song>> fetchSodaSceneTracks(SodaSceneMode mode) => _fetchSongTab(
    feedPreference: mode.isLocal
        ? {'preference_mode': mode.preferenceMode}
        : {'scene_mode_id': mode.sceneModeId},
  );

  @override
  Future<List<Song>> fetchSodaRadioTracks(String radioId) async {
    final raw = stripSodaId(radioId).replaceFirst('radio:', '');
    final json = await _protocol.pcPostJson('/luna/pc/feed/radio/tracks', {
      'radio_id': raw,
      'cursor': '',
      'flow_type': 0,
      'played_media': const <Object?>[],
    });
    final songs = parseSodaFeedItems(json);
    if (songs.isEmpty) {
      throw const MusicFailure('该电台暂时没有可播放的歌曲');
    }
    return songs;
  }

  Future<List<Song>> _fetchSongTab({
    Map<String, Object?>? feedPreference,
  }) async {
    final first = _mixSessionCount == 0;
    _mixSessionCount++;
    final body = <String, Object?>{
      'played_media': const <Object?>[],
      'did_first_use_time': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      'is_first_request': first,
      'is_did_first_request': first,
      'feed_counts': {'mix_session_count': _mixSessionCount},
      'feed_preference': ?feedPreference,
    };
    final json = await _protocol.pcPostJson('/luna/pc/feed/song-tab', body);
    return parseSodaFeedItems(json);
  }

  // ---------------------------------------------------------------------------
  // 歌单详情与播放取流（含加密流自动解密）
  // ---------------------------------------------------------------------------

  @override
  Future<PlaylistPage> playlist(String id, {int offset = 0}) async {
    final rawId = stripSodaId(id);
    final json = await _protocol.pcGetJson(
      '/luna/pc/playlist/detail',
      extra: [
        MapEntry('playlist_id', rawId),
        MapEntry('cursor', offset > 0 ? '$offset' : ''),
        const MapEntry('count', '100'),
      ],
    );
    final info =
        parseSodaPlaylist(json['playlist'] ?? json['playlist_info'] ?? json) ??
        Playlist(id: sodaId(rawId), name: '汽水歌单');
    final tracks = <Song>[];
    for (final item in asList(json['tracks'] ?? json['media_resources'])) {
      final song = parseSodaTrack(item);
      if (song != null) tracks.add(song);
    }
    final total = info.count > tracks.length ? info.count : tracks.length;
    return PlaylistPage(info, tracks, total: total);
  }

  @override
  Future<StreamSource> stream(
    String songId, {
    AudioQuality quality = AudioQuality.exhigh,
  }) async {
    final rawId = stripSodaId(songId);
    final candidates = <_SodaStreamCandidate>[];
    Object? pcError;

    // 1. 优先尝试 PC 签名接口（登录且开启签名服务时可拿整曲与高音质）
    var pcCount = 0;
    if (_protocol.hasSession && _protocol.signerConfig.active != null) {
      try {
        final pcJson = await _protocol.pcPostJson('/luna/pc/track_v2', {
          'track_id': rawId,
          'media_type': 'track',
          'queue_type': 'favorite_track_playlist',
          'scene_name': 'library',
        });
        final pcList = await _resolveStreamCandidates(pcJson);
        pcCount = pcList.length;
        candidates.addAll(pcList);
      } catch (e) {
        pcError = e;
      }
    }

    // 2. 无候选时，兜底免签 SEO 接口
    var seoCount = 0;
    if (candidates.isEmpty) {
      try {
        final seoJson = await _protocol.seoGetJson(
          '/luna/h5/seo_track',
          query: {'track_id': rawId, 'device_platform': 'web'},
        );
        final seoList = await _resolveStreamCandidates(seoJson);
        seoCount = seoList.length;
        candidates.addAll(seoList);
      } catch (e) {
        if (pcError != null) rethrow;
        if (e is MusicFailure) rethrow;
        throw const MusicFailure('汽水音乐播放地址获取失败');
      }
    }

    if (candidates.isEmpty) {
      if (pcError is MusicFailure) throw pcError;
      throw const MusicFailure('该歌曲暂无可用播放源（可能需要登录汽水会员或启用第三方音源）');
    }

    final chosen = _pickBestCandidate(candidates, quality);
    if (kDebugMode) {
      debugPrint(
        'Soda stream rawId=$rawId pc=$pcCount seo=$seoCount '
        'chosenDur=${chosen.duration.toStringAsFixed(1)}s '
        'quality=${chosen.qualityName} bitrate=${chosen.bitrate} '
        'encrypted=${chosen.playAuth.isNotEmpty} preview=${chosen.isPreview} '
        'pcError=${pcError ?? 'none'}',
      );
    }
    final uri = Uri.tryParse(chosen.url);
    if (uri == null) {
      throw const MusicFailure('汽水音频地址无效');
    }

    // 加密流：下载后通过纯 Dart CENC 解密并写入本地临时缓存文件播放
    if (chosen.playAuth.isNotEmpty) {
      final file = await _downloadAndDecrypt(rawId: rawId, candidate: chosen);
      return StreamSource(
        Uri.file(file.path),
        chosen.mappedQuality.level,
        format: chosen.format,
        isPreview: chosen.isPreview,
      );
    }

    return StreamSource(
      uri,
      chosen.mappedQuality.level,
      format: chosen.format,
      isPreview: chosen.isPreview,
    );
  }

  Future<File> _downloadAndDecrypt({
    required String rawId,
    required _SodaStreamCandidate candidate,
  }) async {
    final response = await _dio.get<List<int>>(
      candidate.url,
      options: Options(
        responseType: ResponseType.bytes,
        headers: const {'User-Agent': sodaPcUserAgent},
      ),
    );
    final rawBytes = response.data;
    if (rawBytes == null || rawBytes.isEmpty) {
      throw const MusicFailure('汽水加密音频下载失败');
    }
    final plain = decryptSodaMp4(
      Uint8List.fromList(rawBytes),
      candidate.playAuth,
    );
    final root = await _cacheDirectoryProvider();
    final dir = Directory('${root.path}/soda_audio');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final ext = candidate.format == 'flac' ? 'flac' : 'm4a';
    final target = File(
      '${dir.path}/${rawId}_${candidate.mappedQuality.level}.$ext',
    );
    final tmp = File('${target.path}.tmp');
    await tmp.writeAsBytes(plain, flush: true);
    await tmp.rename(target.path);
    unawaited(_trimAudioCache(dir));
    return target;
  }

  /// 限制临时解密缓存数量（保留最近 25 个文件），避免占用过多磁盘。
  Future<void> _trimAudioCache(Directory dir) async {
    try {
      final files = await dir
          .list()
          .where((e) => e is File && !e.path.endsWith('.tmp'))
          .cast<File>()
          .toList();
      if (files.length <= 25) return;
      final stats = <({File file, DateTime modified})>[];
      for (final file in files) {
        stats.add((file: file, modified: (await file.stat()).modified));
      }
      stats.sort((a, b) => b.modified.compareTo(a.modified));
      for (final old in stats.skip(25)) {
        try {
          await old.file.delete();
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<List<_SodaStreamCandidate>> _resolveStreamCandidates(
    Map<String, dynamic> json,
  ) async {
    final out = <_SodaStreamCandidate>[];
    final trackPlayer = asMap(json['track_player']);
    final isPreview =
        trackPlayer?['is_preview'] == true || json['is_preview'] == true;

    void addPlayInfoList(Object? rawList) {
      for (final entry in asList(rawList)) {
        final item = asMap(entry);
        if (item == null) continue;
        final main = asString(
          item['MainPlayUrl'] ??
              item['main_play_url'] ??
              item['main_url'] ??
              item['url'],
        );
        final backup = asString(
          item['BackupPlayUrl'] ??
              item['backup_play_url'] ??
              item['backup_url_1'],
        );
        final url = _decodePossibleBase64Url(main.isNotEmpty ? main : backup);
        if (url.isEmpty) continue;
        final qualityName = asString(
          item['Quality'] ??
              item['quality'] ??
              item['definition'] ??
              item['vtype'],
        );
        final bitrate = asInt(item['Bitrate'] ?? item['bitrate']);
        final playAuth = asString(
          item['PlayAuth'] ?? item['play_auth'] ?? item['spade_a'],
        );
        final format = asString(
          item['Format'] ?? item['format'] ?? item['file_type'],
        );
        final rawDur = item['Duration'] ?? item['duration'];
        final dur = rawDur is num
            ? rawDur.toDouble()
            : double.tryParse(rawDur?.toString() ?? '') ?? 0.0;
        out.add(
          _SodaStreamCandidate(
            url: url,
            qualityName: qualityName,
            bitrate: bitrate,
            playAuth: playAuth,
            format: format.isEmpty ? 'm4a' : format,
            isPreview: isPreview || (dur > 0 && dur <= 45),
            duration: dur,
          ),
        );
      }
    }

    // 1. 优先拉取 `track_player.url_player_info`（服务端下发的播放信息 URL）
    final rawPlayerInfo = trackPlayer?['url_player_info'];
    if (rawPlayerInfo is String && rawPlayerInfo.trim().startsWith('http')) {
      try {
        final resp = await _dio.get<dynamic>(
          rawPlayerInfo.trim(),
          options: Options(
            headers: {
              'User-Agent': sodaPcUserAgent,
              if (_protocol.cookieHeader.isNotEmpty)
                'Cookie': _protocol.cookieHeader,
            },
            responseType: ResponseType.plain,
            validateStatus: (_) => true,
          ),
        );
        final text = (resp.data?.toString() ?? '').trim();
        if (text.isNotEmpty) {
          final parsed = asMap(jsonDecode(text));
          final result = asMap(parsed?['Result'] ?? parsed?['result']);
          final data = asMap(result?['Data'] ?? result?['data']);
          addPlayInfoList(
            data?['PlayInfoList'] ??
                data?['play_info_list'] ??
                parsed?['PlayInfoList'],
          );
        }
      } catch (_) {}
    }

    // 2. 提取 `track.audio_info.play_info_list`（含 seo_track 嵌套）
    final seoTrack = asMap(json['seo_track']);
    final trackMap = asMap(
      json['track'] ?? json['track_info'] ?? seoTrack?['track'],
    );
    final audioInfo = asMap(trackMap?['audio_info']);
    addPlayInfoList(audioInfo?['play_info_list'] ?? audioInfo?['PlayInfoList']);

    // 3. 提取 `video_model`（最多连续解包 3 层 JSON 字符串）
    final playerInfoMap = asMap(rawPlayerInfo);
    Object? rawVideoModel =
        playerInfoMap?['video_model'] ??
        trackPlayer?['video_model'] ??
        json['video_model'];
    for (var i = 0; i < 3; i++) {
      if (rawVideoModel is String && rawVideoModel.trim().isNotEmpty) {
        try {
          rawVideoModel = jsonDecode(rawVideoModel);
        } catch (_) {
          break;
        }
      } else {
        break;
      }
    }
    final videoModel = asMap(rawVideoModel);
    if (videoModel != null) {
      final videoList = asMap(videoModel['video_list']);
      if (videoList != null) {
        addPlayInfoList(videoList.values.toList());
      }
      addPlayInfoList(
        videoModel['play_info_list'] ?? videoModel['PlayInfoList'],
      );
    }

    // 4. 兜底直接 URL
    final directUrl = _decodePossibleBase64Url(
      asString(trackPlayer?['url'] ?? trackPlayer?['main_url']),
    );
    if (directUrl.isNotEmpty) {
      out.add(
        _SodaStreamCandidate(
          url: directUrl,
          qualityName: asString(trackPlayer?['quality']),
          bitrate: asInt(trackPlayer?['bitrate']),
          playAuth: asString(
            trackPlayer?['spade_a'] ?? trackPlayer?['play_auth'],
          ),
          format: asString(trackPlayer?['format']).isEmpty
              ? 'm4a'
              : asString(trackPlayer?['format']),
          isPreview: isPreview,
        ),
      );
    }
    return out;
  }

  String _decodePossibleBase64Url(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    try {
      final decoded = utf8.decode(base64Decode(trimmed)).trim();
      if (decoded.startsWith('http://') || decoded.startsWith('https://')) {
        return decoded;
      }
    } catch (_) {}
    return '';
  }

  _SodaStreamCandidate _pickBestCandidate(
    List<_SodaStreamCandidate> candidates,
    AudioQuality target,
  ) {
    final targetRank = _qualityTargetRank(target);
    // 优先选择不超过目标档位且分数最高的流；若无匹配则回退整体最高分。
    final within = candidates.where((c) => c.rank <= targetRank).toList();
    final pool = within.isNotEmpty ? within : candidates;
    pool.sort((a, b) {
      if (a.isPreview != b.isPreview) return a.isPreview ? 1 : -1;
      // 整曲优先于试听片段（时长差异超过 10 秒时优先选更长流）。
      if ((a.duration - b.duration).abs() > 10) {
        return b.duration.compareTo(a.duration);
      }
      final rankCmp = b.rank.compareTo(a.rank);
      if (rankCmp != 0) return rankCmp;
      return b.bitrate.compareTo(a.bitrate);
    });
    return pool.first;
  }

  // ---------------------------------------------------------------------------
  // 歌词
  // ---------------------------------------------------------------------------

  @override
  Future<SongLyrics> lyrics(String songId) async {
    final rawId = stripSodaId(songId);
    try {
      final json = await _protocol.seoGetJson(
        '/luna/h5/seo_track',
        query: {'track_id': rawId, 'device_platform': 'web'},
      );
      final seoTrack = asMap(json['seo_track']);
      final lyricMap = asMap(seoTrack?['lyric'] ?? json['lyric']);
      final content = asString(lyricMap?['content']);
      if (content.isNotEmpty) {
        return parseSodaLyrics(content);
      }
    } catch (_) {}

    if (_protocol.hasSession && _protocol.signerConfig.active != null) {
      try {
        final pcJson = await _protocol.pcPostJson('/luna/pc/track_v2', {
          'track_id': rawId,
          'media_type': 'track',
          'queue_type': 'favorite_track_playlist',
          'scene_name': 'library',
        });
        final lyricMap = asMap(pcJson['lyric']);
        final content = asString(lyricMap?['content']);
        if (content.isNotEmpty) {
          return parseSodaLyrics(content);
        }
      } catch (_) {}
    }
    return const SongLyrics();
  }

  // ---------------------------------------------------------------------------
  // 搜索（支持歌曲、歌手、专辑、歌单；天然参与聚合搜索）
  // ---------------------------------------------------------------------------

  @override
  Future<SearchPage> search(
    String query, {
    SearchCategory category = SearchCategory.songs,
    int offset = 0,
  }) async {
    final keyword = query.trim();
    if (keyword.isEmpty || category == SearchCategory.users) {
      return const SearchPage();
    }
    final json = await _protocol.pcGetJson(
      '/luna/pc/search/all',
      extra: [
        MapEntry('q', keyword),
        MapEntry('cursor', '$offset'),
        const MapEntry('count', '30'),
      ],
    );
    return _parseSearchAll(json, category, offset);
  }

  SearchPage _parseSearchAll(
    Map<String, dynamic> json,
    SearchCategory category,
    int offset,
  ) {
    final songs = <Song>[];
    final artists = <SearchArtist>[];
    final albums = <SearchAlbum>[];
    final playlists = <Playlist>[];
    final seenSongs = <String>{};
    final seenArtists = <String>{};
    final seenAlbums = <String>{};
    final seenPlaylists = <String>{};
    var more = false;

    for (final group in asList(json['result_groups'])) {
      final gm = asMap(group);
      if (gm == null) continue;
      if (gm['has_more'] == true) more = true;
      for (final item in asList(gm['data'] ?? gm['items'])) {
        final im = asMap(item);
        if (im == null) continue;
        final entity = asMap(im['entity']) ?? im;
        if (category == SearchCategory.songs) {
          final song = parseSodaTrack(entity['track'] ?? entity);
          if (song != null && seenSongs.add(song.id)) songs.add(song);
        } else if (category == SearchCategory.artists) {
          final artist = parseSodaArtist(entity['artist'] ?? entity);
          if (artist != null && seenArtists.add(artist.id)) {
            artists.add(
              SearchArtist(
                id: artist.id,
                name: artist.name,
                artwork: artist.artwork,
              ),
            );
          }
        } else if (category == SearchCategory.albums) {
          final album = parseSodaAlbum(entity['album'] ?? entity);
          if (album != null && seenAlbums.add(album.id)) {
            albums.add(
              SearchAlbum(
                id: album.id,
                name: album.name,
                artwork: album.artwork,
                artist: album.artists.map((a) => a.name).join(' / '),
              ),
            );
          }
        } else if (category == SearchCategory.playlists) {
          final pl = parseSodaPlaylist(entity['playlist'] ?? entity);
          if (pl != null && seenPlaylists.add(pl.id)) playlists.add(pl);
        }
      }
    }

    final count = switch (category) {
      SearchCategory.songs => songs.length,
      SearchCategory.artists => artists.length,
      SearchCategory.albums => albums.length,
      SearchCategory.playlists => playlists.length,
      SearchCategory.users => 0,
    };
    return SearchPage(
      songs: songs,
      artists: artists,
      albums: albums,
      playlists: playlists,
      total: more && count > 0 ? offset + count + 1 : offset + count,
      rawCount: count,
    );
  }

  // ---------------------------------------------------------------------------
  // 音乐库与歌单管理
  // ---------------------------------------------------------------------------

  @override
  Future<List<Playlist>> userPlaylists(String userId) async {
    if (!_protocol.hasSession) return const [];
    final created = <Playlist>[];
    final collected = <Playlist>[];
    final seen = <String>{};

    final myJson = await _protocol.pcGetJson(
      '/luna/pc/me/playlist',
      extra: const [MapEntry('cursor', ''), MapEntry('count', '50')],
    );
    for (final item in asList(myJson['playlists'])) {
      final p = parseSodaPlaylist(
        item,
        subscribed: false,
        fallbackCreatorId: stripSodaId(userId),
      );
      if (p != null && seen.add(p.id)) created.add(p);
    }

    try {
      final colJson = await _protocol.pcGetJson(
        '/luna/me/collection/mixed',
        extra: const [
          MapEntry('cursor', ''),
          MapEntry('count', '500'),
          MapEntry('item_types', 'playlist'),
        ],
      );
      for (final item in asList(colJson['mixed_collections'])) {
        final im = asMap(item);
        final entity = asMap(im?['entity']) ?? im;
        final p = parseSodaPlaylist(
          entity?['playlist'] ?? entity,
          subscribed: true,
        );
        if (p != null && seen.add(p.id)) collected.add(p);
      }
    } catch (_) {
      // 空列表或收藏接口失败时保留自建歌单。
    }

    return [...created, ...collected];
  }

  @override
  Future<Set<String>> likedSongIds(String userId) async {
    if (!_protocol.hasSession) return const {};
    final playlists = await userPlaylists(userId);
    final liked = playlists.where((p) => p.isLikedSongs).firstOrNull;
    if (liked == null) return const {};
    final page = await playlist(liked.id);
    return page.songs.map((s) => s.id).toSet();
  }

  @override
  Future<List<Song>> songDetails(List<String> ids) async {
    final out = <Song>[];
    for (final id in ids.take(20)) {
      try {
        final json = await _protocol.seoGetJson(
          '/luna/h5/seo_track',
          query: {'track_id': stripSodaId(id), 'device_platform': 'web'},
        );
        final seoTrack = asMap(json['seo_track']);
        final song = parseSodaTrack(seoTrack?['track'] ?? json['track']);
        if (song != null) out.add(song);
      } catch (_) {}
    }
    return out;
  }

  @override
  Future<void> setSongLiked(String songId, bool liked) async {
    _requireLogin();
    final path = liked
        ? '/luna/pc/me/collection/media'
        : '/luna/pc/me/collection/media/delete';
    final json = await _protocol.pcPostJson(path, {
      'media': [
        {'id': stripSodaId(songId), 'type': 'track'},
      ],
    });
    if (!sodaResponseIsOk(json)) {
      throw MusicFailure(sodaErrorMessage(json, liked ? '收藏歌曲失败' : '取消喜欢失败'));
    }
  }

  @override
  Future<Playlist> createPlaylist(String name) async {
    _requireLogin();
    final trimmed = name.trim();
    if (trimmed.isEmpty) throw const MusicFailure('请输入歌单名称');
    if (trimmed.length > 30) {
      throw const MusicFailure('汽水音乐歌单名称不能超过 30 个字符');
    }
    final json = await _protocol.pcPostJson('/luna/pc/me/playlist', {
      'name': trimmed,
      'is_private': false,
      'media': const <Object?>[],
    });
    if (!sodaResponseIsOk(json)) {
      throw MusicFailure(sodaErrorMessage(json, '创建歌单失败'));
    }
    final parsed = parseSodaPlaylist(
      json['playlist'] ?? json,
      fallbackCreatorId: _cachedProfile == null
          ? null
          : stripSodaId(_cachedProfile!.id),
    );
    if (parsed == null) throw const MusicFailure('创建歌单成功但返回数据异常');
    return parsed;
  }

  @override
  Future<void> renamePlaylist(String id, String name) async {
    _requireLogin();
    final trimmed = name.trim();
    if (trimmed.isEmpty) throw const MusicFailure('请输入歌单名称');
    if (trimmed.length > 30) {
      throw const MusicFailure('汽水音乐歌单名称不能超过 30 个字符');
    }
    final json = await _protocol.pcPostJson('/luna/pc/me/playlist/update', {
      'playlist_id': stripSodaId(id),
      'name': trimmed,
    });
    if (!sodaResponseIsOk(json)) {
      throw MusicFailure(sodaErrorMessage(json, '修改歌单名称失败'));
    }
  }

  @override
  Future<void> deletePlaylist(String id) async {
    _requireLogin();
    final json = await _protocol.pcPostJson('/luna/pc/me/playlist/delete', {
      'playlist_ids': [stripSodaId(id)],
    });
    if (!sodaResponseIsOk(json)) {
      throw MusicFailure(sodaErrorMessage(json, '删除歌单失败'));
    }
  }

  @override
  Future<void> changePlaylistSongs(
    String id,
    List<String> songIds, {
    required bool add,
  }) async {
    _requireLogin();
    final path = add
        ? '/luna/pc/me/playlist/media/append'
        : '/luna/pc/me/playlist/media/delete';
    final json = await _protocol.pcPostJson(path, {
      'playlist_id': stripSodaId(id),
      'media': [
        for (final sid in songIds) {'id': stripSodaId(sid), 'type': 'track'},
      ],
    });
    if (!sodaResponseIsOk(json)) {
      throw MusicFailure(sodaErrorMessage(json, add ? '添加到歌单失败' : '从歌单移除失败'));
    }
  }

  @override
  Future<void> setPlaylistSubscribed(String id, bool subscribed) async {
    _requireLogin();
    final path = subscribed
        ? '/luna/pc/me/collection/playlist'
        : '/luna/pc/me/collection/playlist/delete';
    final json = await _protocol.pcPostJson(path, {
      'playlist_ids': [stripSodaId(id)],
    });
    if (!sodaResponseIsOk(json)) {
      throw MusicFailure(
        sodaErrorMessage(json, subscribed ? '收藏歌单失败' : '取消收藏失败'),
      );
    }
  }

  // ---------------------------------------------------------------------------
  // 歌手与专辑
  // ---------------------------------------------------------------------------

  @override
  Future<ArtistPage> artist(String id) async {
    final rawId = stripSodaId(id);
    final json = await _protocol.pcGetJson('/luna/pc/artists/$rawId');
    final profile =
        parseSodaArtist(json['artist_info'] ?? json['artist'] ?? json) ??
        ArtistProfile(id: sodaId(rawId), name: '汽水音乐人');
    final hotSongs = [
      for (final item in asList(json['hot_tracks'] ?? json['tracks']))
        ?parseSodaTrack(item),
    ];
    return ArtistPage(profile, hotSongs);
  }

  @override
  Future<List<Song>> artistLatestSongs(String id) async {
    final rawId = stripSodaId(id);
    final json = await _protocol.pcGetJson(
      '/luna/pc/artists/$rawId/tracks',
      extra: const [MapEntry('cursor', ''), MapEntry('count', '50')],
    );
    return [for (final item in asList(json['tracks'])) ?parseSodaTrack(item)];
  }

  @override
  Future<AlbumListPage> artistAlbums(String id, {int offset = 0}) async {
    final rawId = stripSodaId(id);
    final json = await _protocol.pcGetJson(
      '/luna/pc/artists/$rawId/albums',
      extra: [
        MapEntry('cursor', offset > 0 ? '$offset' : ''),
        const MapEntry('count', '30'),
      ],
    );
    final albums = [
      for (final item in asList(json['albums'])) ?parseSodaAlbum(item),
    ];
    final hasMore = json['has_more'] == true;
    final next =
        int.tryParse(asString(json['next_cursor'])) ?? (offset + albums.length);
    return AlbumListPage(albums, hasMore: hasMore, nextOffset: next);
  }

  @override
  Future<AlbumPage> album(String id) async {
    final rawId = stripSodaId(id);
    final json = await _protocol.pcGetJson('/luna/pc/albums/$rawId');
    final profile =
        parseSodaAlbum(json['album_info'] ?? json['album'] ?? json) ??
        AlbumProfile(id: sodaId(rawId), name: '汽水专辑');
    final songs = [
      for (final item in asList(json['tracks'])) ?parseSodaTrack(item),
    ];
    return AlbumPage(profile, songs);
  }

  @override
  Future<void> followArtist(String id, bool follow) async {
    _requireLogin();
    final path = follow
        ? '/luna/pc/me/collection/artist'
        : '/luna/pc/me/collection/artist/delete';
    final json = await _protocol.pcPostJson(path, {
      'artist_ids': [stripSodaId(id)],
    });
    if (!sodaResponseIsOk(json)) {
      throw MusicFailure(sodaErrorMessage(json, follow ? '关注歌手失败' : '取消关注失败'));
    }
  }

  // ---------------------------------------------------------------------------
  // 榜单、评论、电台与第三方音源对接
  // ---------------------------------------------------------------------------

  @override
  Future<List<MusicChart>> charts() async {
    final page = await fetchSodaDiscoverCards();
    return [
      for (final card in page.cards.where((c) => !c.isRadio).take(12))
        MusicChart(
          Playlist(
            id: card.id,
            name: card.title,
            artwork: card.artwork,
            count: card.trackCount,
          ),
        ),
    ];
  }

  @override
  Future<CommentPage> comments(
    String songId, {
    int offset = 0,
    int limit = 20,
  }) async => const CommentPage();

  @override
  Future<List<SongComment>> commentReplies(
    String songId,
    String commentId, {
    int limit = 20,
  }) async => const [];

  @override
  Future<void> likeComment(String songId, String commentId, bool liked) async =>
      throw const MusicFailure('汽水音乐暂不支持评论点赞');

  @override
  Future<void> publishComment(String songId, String content) async =>
      throw const MusicFailure('汽水音乐暂不支持发表评论');

  @override
  Future<void> replyComment(
    String songId,
    String commentId,
    String content,
  ) async => throw const MusicFailure('汽水音乐暂不支持回复评论');

  @override
  Future<List<Song>> personalFm(RadioMode mode) {
    final pref = switch (mode) {
      RadioMode.familiar => {'preference_mode': 'familiar'},
      RadioMode.explore => {'preference_mode': 'fresh'},
      RadioMode.recommended || RadioMode.heart => null,
    };
    return _fetchSongTab(feedPreference: pref);
  }

  @override
  Future<void> trashFm(String songId) async =>
      throw const MusicFailure('汽水音乐暂不提供不喜欢操作');

  @override
  Future<List<Song>> heartSongs({
    required String songId,
    required String startSongId,
    required String playlistId,
  }) => _fetchSongTab();

  @override
  Future<SourceTrack> sourceTrack(String songId) async {
    final raw = stripSodaId(songId);
    return SourceTrack(id: raw, mid: raw);
  }

  void _requireLogin() {
    if (!_protocol.hasSession) {
      throw const MusicFailure('请先登录汽水音乐账号');
    }
  }
}

class _SodaStreamCandidate {
  const _SodaStreamCandidate({
    required this.url,
    required this.qualityName,
    required this.bitrate,
    required this.playAuth,
    required this.format,
    required this.isPreview,
    this.duration = 0,
  });

  final String url;
  final String qualityName;
  final int bitrate;
  final String playAuth;
  final String format;
  final bool isPreview;
  final double duration;

  int get rank {
    final q = qualityName.toLowerCase();
    final f = format.toLowerCase();
    if (q.contains('hires') || q.contains('hi_res') || q.contains('hi-res')) {
      return 110;
    }
    if (q.contains('lossless') || f == 'flac' || bitrate >= 700000) {
      return 100;
    }
    if (q.contains('dolby') || q.contains('spatial') || q.contains('atmos')) {
      return 88;
    }
    if (q.contains('highest') || q.contains('hq') || bitrate >= 250000) {
      return 80;
    }
    if (q.contains('higher') || q.contains('medium') || bitrate >= 160000) {
      return 70;
    }
    return 50;
  }

  AudioQuality get mappedQuality => switch (rank) {
    >= 110 => AudioQuality.hires,
    >= 100 => AudioQuality.lossless,
    >= 88 => AudioQuality.vivid,
    >= 80 => AudioQuality.exhigh,
    >= 70 => AudioQuality.higher,
    _ => AudioQuality.standard,
  };
}

int _qualityTargetRank(AudioQuality quality) => switch (quality) {
  AudioQuality.hires ||
  AudioQuality.jymaster ||
  AudioQuality.sky ||
  AudioQuality.jyeffect => 110,
  AudioQuality.lossless => 100,
  AudioQuality.vivid => 88,
  AudioQuality.exhigh => 80,
  AudioQuality.higher => 70,
  AudioQuality.standard => 50,
};
