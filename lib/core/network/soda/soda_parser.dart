import '../../models/catalog.dart';
import '../../models/music.dart';
import '../../models/soda_discover.dart';
import 'soda_protocol.dart';

/// 本地默认听歌模式（与 sodam-main 保持一致：熟悉模式、新鲜模式）。
const List<SodaSceneMode> defaultLocalSodaScenes = [
  SodaSceneMode(id: 'local:familiar', name: '熟悉模式', preferenceMode: 'familiar'),
  SodaSceneMode(id: 'local:fresh', name: '新鲜模式', preferenceMode: 'fresh'),
];

Map<String, dynamic>? asMap(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : null;

List<dynamic> asList(Object? value) => value is List ? value : const [];

int asInt(Object? value, [int fallback = 0]) {
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim()) ?? fallback;
  return fallback;
}

String asString(Object? value) => value?.toString().trim() ?? '';

/// 解析汽水单曲对象（兼容 `track`、`entity.track_wrapper.track`、`entity.track` 等多种嵌套结构）。
Song? parseSodaTrack(Object? raw) {
  var map = asMap(raw);
  if (map == null) return null;
  final entity = asMap(map['entity']);
  final entityWrapper = asMap(entity?['track_wrapper']);
  final directWrapper = asMap(map['track_wrapper']);
  if (entityWrapper?['track'] is Map) {
    map = asMap(entityWrapper!['track'])!;
  } else if (directWrapper?['track'] is Map) {
    map = asMap(directWrapper!['track'])!;
  } else if (entity?['track'] is Map) {
    map = asMap(entity!['track'])!;
  } else if (map['track'] is Map) {
    map = asMap(map['track'])!;
  }
  final rawId = asString(map['id'] ?? map['track_id']);
  final name = asString(map['name'] ?? map['title']);
  if (rawId.isEmpty || name.isEmpty) return null;

  final artists = <ArtistRef>[];
  for (final item in asList(map['artists'])) {
    final am = asMap(item);
    if (am == null) continue;
    final aid = asString(am['id'] ?? am['artist_id']);
    final aname = asString(am['name']);
    if (aname.isEmpty) continue;
    artists.add(ArtistRef(aid.isEmpty ? '' : sodaId(aid), aname));
  }
  final artistName = artists.isNotEmpty
      ? artists.map((a) => a.name).join(' / ')
      : asString(map['artist_name'] ?? map['author']);

  final albumMap = asMap(map['album']);
  final rawAlbumId = asString(albumMap?['id'] ?? map['album_id']);
  final albumName = asString(albumMap?['name'] ?? map['album_name']);
  final artwork =
      buildSodaImageUrl(albumMap?['url_cover']) ??
      buildSodaImageUrl(map['url_cover']) ??
      buildSodaImageUrl(map['cover']);

  final rawDuration = asInt(map['duration']);
  // 汽水部分接口返回毫秒，部分返回秒（< 10000 视为秒）。
  final durationMs = rawDuration <= 0
      ? 0
      : rawDuration < 10000
      ? rawDuration * 1000
      : rawDuration;

  return Song(
    id: sodaId(rawId),
    name: name,
    artist: artistName.isEmpty ? '未知歌手' : artistName,
    album: albumName,
    albumId: rawAlbumId.isEmpty ? '' : sodaId(rawAlbumId),
    artists: artists,
    artwork: artwork,
    duration: Duration(milliseconds: durationMs),
  );
}

/// 解析汽水歌单对象（自动识别系统“我喜欢的音乐”并设置 `specialType = 5`）。
Playlist? parseSodaPlaylist(
  Object? raw, {
  bool subscribed = false,
  String? fallbackCreatorId,
}) {
  var map = asMap(raw);
  if (map == null) return null;
  if (map['playlist'] is Map) {
    map = asMap(map['playlist'])!;
  }
  final rawId = asString(map['id'] ?? map['playlist_id']);
  final publicTitle = asString(map['public_title']);
  final title = publicTitle.isNotEmpty
      ? publicTitle
      : asString(map['title'] ?? map['name']);
  if (rawId.isEmpty || title.isEmpty) return null;

  final owner = asMap(map['owner'] ?? map['creator']);
  final rawCreatorId = asString(
    owner?['id'] ?? owner?['user_id'] ?? map['owner_id'] ?? fallbackCreatorId,
  );
  final creatorName = asString(owner?['nickname'] ?? owner?['name']);
  final isLiked =
      map['is_favorite'] == true ||
      map['playlist_type'] == 1 ||
      title == '我喜欢的音乐' ||
      title.contains('我喜欢');

  final trackCount = asInt(
    map['count_tracks'] ?? map['track_count'] ?? map['count'],
  );
  final playCount = asInt(
    map['stats'] is Map
        ? (map['stats'] as Map)['count_played']
        : map['play_count'],
  );

  return Playlist(
    id: sodaId(rawId),
    name: title,
    artwork:
        buildSodaImageUrl(map['url_cover']) ??
        buildSodaImageUrl(map['cover']) ??
        buildSodaImageUrl(map['cover_url']),
    count: trackCount,
    playCount: playCount,
    description: asString(map['desc'] ?? map['description']),
    creator: creatorName,
    creatorId: rawCreatorId.isEmpty ? '' : sodaId(rawCreatorId),
    subscribed: subscribed,
    specialType: isLiked ? 5 : 0,
  );
}

/// 解析汽水音乐人摘要/详情。
ArtistProfile? parseSodaArtist(Object? raw) {
  var map = asMap(raw);
  if (map == null) return null;
  if (map['artist'] is Map) {
    map = asMap(map['artist'])!;
  } else if (map['artist_info'] is Map) {
    map = asMap(map['artist_info'])!;
  }
  final rawId = asString(map['id'] ?? map['artist_id']);
  final name = asString(map['name']);
  if (rawId.isEmpty || name.isEmpty) return null;
  final artwork =
      buildSodaImageUrl(map['url_avatar']) ??
      buildSodaImageUrl(map['avatar']) ??
      buildSodaImageUrl(map['url_cover']);
  return ArtistProfile(
    id: sodaId(rawId),
    name: name,
    artwork: artwork,
    portrait: artwork,
    description: asString(map['profile'] ?? map['desc'] ?? map['description']),
    songCount: asInt(map['count_tracks'] ?? map['track_count']),
    albumCount: asInt(map['count_albums'] ?? map['album_count']),
    followed: map['is_collected'] == true || map['followed'] == true,
  );
}

/// 解析汽水专辑摘要/详情。
AlbumProfile? parseSodaAlbum(Object? raw) {
  var map = asMap(raw);
  if (map == null) return null;
  if (map['album'] is Map) {
    map = asMap(map['album'])!;
  } else if (map['album_info'] is Map) {
    map = asMap(map['album_info'])!;
  }
  final rawId = asString(map['id'] ?? map['album_id']);
  final name = asString(map['name'] ?? map['title']);
  if (rawId.isEmpty || name.isEmpty) return null;

  final artists = <ArtistRef>[];
  for (final item in asList(map['artists'])) {
    final am = asMap(item);
    if (am == null) continue;
    final aid = asString(am['id'] ?? am['artist_id']);
    final aname = asString(am['name']);
    if (aname.isEmpty) continue;
    artists.add(ArtistRef(aid.isEmpty ? '' : sodaId(aid), aname));
  }
  final releaseSec = asInt(map['release_date']);
  DateTime? publishedAt;
  if (releaseSec > 0) {
    publishedAt = DateTime.fromMillisecondsSinceEpoch(
      releaseSec > 1000000000000 ? releaseSec : releaseSec * 1000,
    );
  }
  return AlbumProfile(
    id: sodaId(rawId),
    name: name,
    artwork:
        buildSodaImageUrl(map['url_cover']) ??
        buildSodaImageUrl(map['cover']) ??
        buildSodaImageUrl(map['cover_url']),
    artists: artists,
    publishedAt: publishedAt,
    description: asString(map['intro'] ?? map['desc'] ?? map['description']),
    company: asString(map['company']),
    count: asInt(map['count_tracks'] ?? map['track_count']),
    type: asString(map['sub_type'] ?? map['type']),
  );
}

/// 解析 `/luna/pc/feed/mode` 为常用听歌模式列表（前置本地「熟悉模式」「新鲜模式」）。
List<SodaSceneMode> parseSodaFeedModes(Map<String, dynamic> json) {
  final out = <SodaSceneMode>[...defaultLocalSodaScenes];
  final seen = <String>{for (final m in out) m.id};
  for (final block in asList(json['feed_mode_block'])) {
    final bm = asMap(block);
    if (bm == null) continue;
    for (final entry in asList(bm['feed_mode'])) {
      final em = asMap(entry);
      if (em == null) continue;
      final text = asString(em['text']);
      if (text.isEmpty) continue;
      final entity = asMap(em['entity']);
      final scene = asMap(entity?['feed_scene_mode']);
      final sceneModeId = asInt(scene?['scene_mode_id'], -1);
      final subQueueType = asString(scene?['sub_queue_type']);
      if (sceneModeId < 0) continue;
      final id = 'scene:$sceneModeId';
      if (!seen.add(id)) continue;
      out.add(
        SodaSceneMode(
          id: id,
          name: text,
          sceneModeId: sceneModeId,
          subQueueType: subQueueType,
          artwork: buildSodaImageUrl(em['url_info']),
        ),
      );
    }
  }
  return out;
}

/// 解析 `/luna/pc/discover` 与 `/luna/pc/discover/mix` 中的探索歌单/电台卡片。
SodaDiscoverCardPage parseSodaDiscoverCards(Map<String, dynamic> json) {
  final cards = <SodaDiscoverCard>[];
  final exposedRadios = <String>[];
  final seen = <String>{};

  void collectInnerBlocks(List<dynamic> innerBlocks) {
    for (final ib in innerBlocks) {
      final ibm = asMap(ib);
      if (ibm == null) continue;

      final directEntity = asMap(ibm['entity']);
      final directPlaylist = asMap(directEntity?['playlist']);
      if (directPlaylist != null) {
        final parsed = parseSodaPlaylist(directPlaylist);
        if (parsed != null && seen.add(parsed.id)) {
          cards.add(
            SodaDiscoverCard(
              id: parsed.id,
              title: parsed.name,
              subtitle: parsed.count > 0 ? '${parsed.count} 首' : '歌单',
              artwork: parsed.artwork,
              isRadio: false,
              trackCount: parsed.count,
            ),
          );
        }
      }

      for (final res in asList(ibm['resources'])) {
        final rm = asMap(res);
        if (rm == null) continue;
        final entity = asMap(rm['entity']);

        final playlistMap = asMap(entity?['playlist']);
        if (playlistMap != null) {
          final parsed = parseSodaPlaylist(playlistMap);
          if (parsed != null && seen.add(parsed.id)) {
            cards.add(
              SodaDiscoverCard(
                id: parsed.id,
                title: parsed.name,
                subtitle: parsed.count > 0 ? '${parsed.count} 首' : '歌单',
                artwork: parsed.artwork,
                isRadio: false,
                trackCount: parsed.count,
              ),
            );
          }
          continue;
        }

        if (asString(rm['type']) == 'radio') {
          final style = asMap(rm['style']);
          final link = asString(style?['link']);
          final rawId = asString(rm['resource_id']).isNotEmpty
              ? asString(rm['resource_id'])
              : (Uri.tryParse(link)?.queryParameters['queue_id'] ?? '');
          final title = asString(style?['title']).isNotEmpty
              ? asString(style?['title'])
              : '电台';
          final covers = asList(style?['cover_url_list']);
          final cover = covers.isNotEmpty
              ? buildSodaImageUrl(covers.first)
              : null;
          if (rawId.isNotEmpty && seen.add('radio:$rawId')) {
            exposedRadios.add(rawId);
            cards.add(
              SodaDiscoverCard(
                id: sodaId('radio:$rawId'),
                title: title,
                subtitle: '电台',
                artwork: cover,
                isRadio: true,
                rawRadioId: rawId,
              ),
            );
          }
          continue;
        }

        final radioMap = asMap(entity?['radio']);
        if (radioMap != null) {
          final rawId = asString(radioMap['radio_id'] ?? radioMap['id']);
          final title = asString(radioMap['radio_name'] ?? radioMap['title']);
          if (rawId.isNotEmpty &&
              title.isNotEmpty &&
              seen.add('radio:$rawId')) {
            exposedRadios.add(rawId);
            cards.add(
              SodaDiscoverCard(
                id: sodaId('radio:$rawId'),
                title: title,
                subtitle: '电台',
                artwork:
                    buildSodaImageUrl(radioMap['image_url']) ??
                    buildSodaImageUrl(radioMap['url_cover']),
                isRadio: true,
                rawRadioId: rawId,
              ),
            );
          }
        }
      }
    }
  }

  // `/luna/pc/discover` 顶层包含 `blocks[]`
  for (final block in asList(json['blocks'])) {
    final bm = asMap(block);
    if (bm == null) continue;
    collectInnerBlocks(asList(bm['inner_block']));
  }
  // `/luna/pc/discover/mix` 顶层直接包含 `inner_block[]`
  collectInnerBlocks(asList(json['inner_block']));

  return SodaDiscoverCardPage(
    cards: cards,
    hasMore: json['has_more'] == true || cards.isNotEmpty,
    exposedRadioIds: exposedRadios,
  );
}

/// 解析 `/luna/pc/feed/song-tab` 与 `/luna/pc/feed/radio/tracks` 返回的曲目列表。
List<Song> parseSodaFeedItems(Map<String, dynamic> json) {
  final songs = <Song>[];
  final seen = <String>{};
  for (final item in asList(json['items'] ?? json['tracks'])) {
    final song = parseSodaTrack(item);
    if (song != null && seen.add(song.id)) {
      songs.add(song);
    }
  }
  return songs;
}
