import '../models/music.dart';

Map<String, dynamic> songCatalogLinks(Song song) => {
  'albumId': song.albumId,
  'artists': [
    for (final artist in song.artists.take(100))
      {'id': artist.id, 'name': artist.name},
  ],
};

/// Additive, optional metadata: old snapshots remain readable and invalid links never erase a queue.
({String albumId, List<ArtistRef> artists}) readSongCatalogLinks(
  Map<String, dynamic> row,
) {
  bool valid(dynamic id) =>
      id is String &&
      id.length <= 256 &&
      ((int.tryParse(id) ?? 0) > 0 ||
          RegExp(r'^qq:[A-Za-z0-9_-]+$').hasMatch(id));
  final artists = <ArtistRef>[];
  final seen = <String>{};
  final raw = row['artists'];
  if (raw is List) {
    for (final artist in raw.take(100).whereType<Map<String, dynamic>>()) {
      if (valid(artist['id']) &&
          artist['name'] is String &&
          (artist['name'] as String).length <= 8192 &&
          seen.add(artist['id'] as String)) {
        artists.add(
          ArtistRef(artist['id'] as String, artist['name'] as String),
        );
      }
    }
  }
  return (
    albumId: valid(row['albumId']) ? row['albumId'] as String : '',
    artists: artists,
  );
}
