import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/models/catalog.dart';

import 'quality_test_support.dart';

const catalogArtists = [ArtistRef('11', '北山乐队'), ArtistRef('12', '南风')];
const catalogSongs = [
  Song(
    id: '101',
    name: '树影 (Shadows)',
    artist: '北山乐队',
    album: '向山而行',
    albumId: '21',
    artists: [ArtistRef('11', '北山乐队')],
    duration: Duration(minutes: 4),
  ),
  Song(
    id: '102',
    name: '夜色 (Night)',
    artist: '北山乐队 / 南风',
    album: '向山而行',
    albumId: '21',
    artists: catalogArtists,
    duration: Duration(minutes: 3),
  ),
];
const latestSongs = [
  Song(
    id: '103',
    name: '远处的灯',
    artist: '北山乐队',
    artists: [ArtistRef('11', '北山乐队')],
    albumId: '22',
  ),
];
final catalogAlbum = AlbumProfile(
  id: '21',
  name: '向山而行 (Into the Mountains)',
  artists: catalogArtists,
  publishedAt: DateTime.utc(2023, 7, 28),
  count: 2,
  description: '一张记录山川与夜色的专辑。\n${List.filled(25, '用音乐留下日常的片段。').join('\n')}',
  company: '独立发行',
  type: '录音室专辑',
);

class CatalogFake extends QualityRepository implements CatalogRepository {
  final artistReads = <String>[];
  final latestReads = <String>[];
  final albumReads = <String>[];
  final albumOffsets = <int>[];
  final follows = <(String, bool)>[];
  Future<ArtistPage> Function(String)? onArtist;
  Future<AlbumPage> Function(String)? onAlbum;
  Future<List<Song>> Function(String)? onLatest;
  Future<AlbumListPage> Function(String, int)? onAlbums;
  Future<void> Function(String, bool)? onFollow;
  String name = '北山乐队';
  @override
  Future<ArtistPage> artist(String id) async {
    artistReads.add(id);
    return onArtist?.call(id) ??
        ArtistPage(
          ArtistProfile(
            id: id,
            name: id == '12' ? '南风' : name,
            songCount: 42,
            albumCount: 3,
            aliases: const ['North Mountain'],
            description:
                '用旋律记录山川与城市的独立乐队。\n${List.filled(20, '音乐来自日常生活中的相遇。').join('\n')}',
          ),
          catalogSongs,
        );
  }

  @override
  Future<List<Song>> artistLatestSongs(String id) async {
    latestReads.add(id);
    return onLatest?.call(id) ?? latestSongs;
  }

  @override
  Future<AlbumPage> album(String id) async {
    albumReads.add(id);
    return onAlbum?.call(id) ?? AlbumPage(catalogAlbum, catalogSongs);
  }

  @override
  Future<AlbumListPage> artistAlbums(String id, {int offset = 0}) async {
    albumOffsets.add(offset);
    return onAlbums?.call(id, offset) ??
        AlbumListPage([catalogAlbum], hasMore: false, nextOffset: 1);
  }

  @override
  Future<void> followArtist(String id, bool follow) async {
    follows.add((id, follow));
    await onFollow?.call(id, follow);
  }
}
