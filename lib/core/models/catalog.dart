import 'music.dart';

class ArtistProfile {
  const ArtistProfile({
    required this.id,
    required this.name,
    this.artwork,
    this.portrait,
    this.description = '',
    this.aliases = const [],
    this.songCount = 0,
    this.albumCount = 0,
    this.followed = false,
  });
  final String id;
  final String name;
  final Uri? artwork;
  final Uri? portrait;
  final String description;
  final List<String> aliases;
  final int songCount;
  final int albumCount;
  final bool followed;
}

class ArtistPage {
  const ArtistPage(this.artist, this.hotSongs);
  final ArtistProfile artist;
  final List<Song> hotSongs;
}

class AlbumProfile {
  const AlbumProfile({
    required this.id,
    required this.name,
    this.artwork,
    this.artists = const [],
    this.publishedAt,
    this.description = '',
    this.company = '',
    this.count = 0,
    this.type = '',
  });
  final String id;
  final String name;
  final Uri? artwork;
  final List<ArtistRef> artists;
  final DateTime? publishedAt;
  final String description;
  final String company;
  final int count;
  final String type;
}

class AlbumPage {
  const AlbumPage(this.album, this.songs);
  final AlbumProfile album;
  final List<Song> songs;
}

class AlbumListPage {
  const AlbumListPage(
    this.albums, {
    required this.hasMore,
    required this.nextOffset,
  });
  final List<AlbumProfile> albums;
  final bool hasMore;
  final int nextOffset;
}

abstract interface class CatalogRepository {
  Future<ArtistPage> artist(String id);
  Future<List<Song>> artistLatestSongs(String id);
  Future<AlbumListPage> artistAlbums(String id, {int offset = 0});
  Future<AlbumPage> album(String id);
  Future<void> followArtist(String id, bool follow);
}

String albumDate(DateTime? date) => date == null
    ? '发行日期未知'
    : '${date.year}.${date.month.toString().padLeft(2, '0')}.${date.day.toString().padLeft(2, '0')}';
