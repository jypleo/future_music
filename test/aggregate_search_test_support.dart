import 'package:mygo_music_mobile/core/models/audio_quality.dart';
import 'package:mygo_music_mobile/core/models/catalog.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/models/music_platform.dart';
import 'package:mygo_music_mobile/core/network/netease_repository.dart';

import 'qq_test_support.dart';
import 'quality_test_support.dart';

class AggregateRepository extends NeteaseRepository {
  AggregateRepository(this.platform) : super(storage: QqMemorySession());
  @override
  final MusicPlatform platform;
  String id(String value) => platform.isQq ? 'qq:$value' : value;
  Song song(String value) => Song(
    id: id(value),
    name: '${platform.name} song $value',
    artist: 'Singer',
    albumId: id('21'),
    artists: [ArtistRef(id('11'), 'Singer')],
  );
  final calls = <String>[];
  final searches = <(String, SearchCategory, int)>[];
  final likes = <String>{};
  Future<SearchPage> Function(String, SearchCategory, int)? onSearch;
  Future<StreamSource> Function(String, AudioQuality)? onStream;
  @override
  String get playbackScope => '${platform.name}:guest';
  @override
  Future<Profile?> account() async =>
      Profile(id('123'), '${platform.name} listener', null);
  @override
  Future<DiscoverFeed> discover({bool personalized = false}) async =>
      const DiscoverFeed();
  @override
  Future<Set<String>> likedSongIds(String userId) async => {...likes};
  @override
  Future<({Set<String> ids, Map<String, Song> songs})> likedPlaylistSongs(
    String userId,
  ) async => (ids: await likedSongIds(userId), songs: const <String, Song>{});
  @override
  Future<void> setSongLiked(String songId, bool liked) async {
    calls.add('like:$songId:$liked');
    liked ? likes.add(songId) : likes.remove(songId);
  }

  @override
  Future<List<Playlist>> userPlaylists(String userId) async {
    calls.add('user:$userId');
    return [Playlist(id: id('owned'), name: 'Owned', creatorId: id('123'))];
  }

  @override
  Future<Playlist> createPlaylist(String name) async {
    calls.add('create:$name');
    return Playlist(id: id('new'), name: name, creatorId: id('123'));
  }

  @override
  Future<void> changePlaylistSongs(
    String playlistId,
    List<String> songIds, {
    required bool add,
  }) async {
    calls.add('add:$playlistId:${songIds.join(',')}');
  }

  @override
  Future<PlaylistPage> playlist(String playlistId, {int offset = 0}) async {
    calls.add('playlist:$playlistId');
    return PlaylistPage(
      Playlist(
        id: playlistId,
        name: '${platform.name} collection',
        creatorId: id('123'),
      ),
      [song('1'), song('2')],
      total: 2,
    );
  }

  @override
  Future<StreamSource> stream(
    String songId, {
    AudioQuality quality = AudioQuality.exhigh,
  }) async {
    calls.add('stream:$songId');
    return onStream?.call(songId, quality) ??
        qualitySource(quality, song: songId);
  }

  @override
  Future<SongLyrics> lyrics(String songId) async {
    calls.add('lyrics:$songId');
    return const SongLyrics(lrc: '[00:00.00]Test lyrics');
  }

  @override
  Future<CommentPage> comments(
    String songId, {
    int offset = 0,
    int limit = 20,
  }) async {
    calls.add('comments:$songId');
    return const CommentPage();
  }

  @override
  Future<ArtistPage> artist(String artistId) async {
    calls.add('artist:$artistId');
    return ArtistPage(ArtistProfile(id: artistId, name: 'Singer'), [song('1')]);
  }

  @override
  Future<AlbumPage> album(String albumId) async {
    calls.add('album:$albumId');
    return AlbumPage(AlbumProfile(id: albumId, name: 'Album'), [song('1')]);
  }

  @override
  Future<SearchPage> search(
    String query, {
    SearchCategory category = SearchCategory.songs,
    int offset = 0,
  }) async {
    searches.add((query, category, offset));
    return onSearch?.call(query, category, offset) ??
        switch (category) {
          SearchCategory.songs => SearchPage(
            songs: [song('1'), song('2')],
            total: 2,
          ),
          SearchCategory.playlists => SearchPage(
            playlists: [
              Playlist(id: id('31'), name: '${platform.name} collection'),
            ],
            total: 1,
          ),
          SearchCategory.artists => SearchPage(
            artists: [SearchArtist(id: id('11'), name: 'Singer')],
            total: 1,
          ),
          SearchCategory.albums => SearchPage(
            albums: [SearchAlbum(id: id('21'), name: 'Album')],
            total: 1,
          ),
          SearchCategory.users => SearchPage(
            users: [Profile(id('41'), 'Listener', null)],
            total: 1,
          ),
        };
  }
}
