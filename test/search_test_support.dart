import 'package:mygo_music_mobile/core/models/music.dart';

import 'catalog_test_support.dart';

class SearchFake extends CatalogFake {
  final searches = <(String, SearchCategory, int)>[];
  Future<SearchPage> Function(String, SearchCategory, int)? onSearch;
  @override
  Future<SearchPage> search(
    String query, {
    SearchCategory category = SearchCategory.songs,
    int offset = 0,
  }) async {
    searches.add((query, category, offset));
    if (onSearch != null) return onSearch!(query, category, offset);
    return switch (category) {
      SearchCategory.songs => const SearchPage(songs: catalogSongs, total: 2),
      SearchCategory.artists => const SearchPage(
        artists: [SearchArtist(id: '11', name: '北山乐队')],
        total: 1,
      ),
      SearchCategory.albums => const SearchPage(
        albums: [SearchAlbum(id: '21', name: '向山而行', artist: '北山乐队')],
        total: 1,
      ),
      SearchCategory.playlists => const SearchPage(
        playlists: [
          Playlist(id: '31', name: '山间歌单', creator: '山间听众', count: 2),
        ],
        total: 1,
      ),
      SearchCategory.users => const SearchPage(
        users: [Profile('41', '山间听众', null)],
        total: 1,
      ),
    };
  }

  final playlistReads = <String>[];
  @override
  Future<PlaylistPage> playlist(String id, {int offset = 0}) async {
    playlistReads.add(id);
    return PlaylistPage(Playlist(id: id, name: '山间歌单'), catalogSongs, total: 2);
  }
}
