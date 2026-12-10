import 'package:mygo_music_mobile/core/models/music.dart';

import 'library_test_support.dart';
import 'quality_test_support.dart';

class PlaylistEditFake extends LibraryFake
    implements PlaylistEditingRepository {
  final writes = <String>[];
  Future<void> Function(String)? onWrite;
  int creates = 0;
  Playlist get made => playlists.firstWhere((p) => p.id == 'made');

  Future<void> _write(String value) async {
    writes.add(value);
    await onWrite?.call(value);
  }

  @override
  Future<Playlist> createPlaylist(String name) async {
    creates++;
    await _write('create:$name');
    final playlist = Playlist(
      id: 'created-$creates',
      name: name,
      creatorId: 'user',
    );
    playlists = [...playlists, playlist];
    return playlist;
  }

  @override
  Future<void> renamePlaylist(String id, String name) async {
    await _write('rename:$id:$name');
    playlists = [
      for (final p in playlists)
        if (p.id == id) p.copyWith(name: name) else p,
    ];
  }

  @override
  Future<void> deletePlaylist(String id) async {
    await _write('delete:$id');
    playlists = playlists.where((p) => p.id != id).toList();
  }

  @override
  Future<void> changePlaylistSongs(
    String id,
    List<String> songIds, {
    required bool add,
  }) => _write('${add ? 'add' : 'remove'}:$id:${songIds.join(',')}');

  @override
  Future<void> setPlaylistSubscribed(String id, bool subscribed) async {
    await _write('subscribe:$id:$subscribed');
    playlists = [
      for (final p in playlists)
        if (p.id == id) p.copyWith(subscribed: subscribed) else p,
    ];
  }
}

class EditableMusicFake extends QualityRepository {
  EditableMusicFake(this.library);
  final PlaylistEditFake library;
  Future<PlaylistPage> Function(String, int)? onPlaylist;
  final offsets = <int>[];
  int reads = 0;
  @override
  Future<PlaylistPage> playlist(String id, {int offset = 0}) async {
    reads++;
    offsets.add(offset);
    if (onPlaylist != null) return onPlaylist!(id, offset);
    final p = library.playlists.firstWhere((p) => p.id == id);
    final songs = library.writes.contains('remove:$id:1')
        ? [qualitySongs[1]]
        : qualitySongs;
    return PlaylistPage(p, songs, total: songs.length);
  }
}
