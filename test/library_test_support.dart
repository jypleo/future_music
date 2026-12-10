import 'dart:async';

import 'package:mygo_music_mobile/core/models/music.dart';

class LibraryFake implements LibraryRepository {
  Set<String> liked = {'1', '2'};
  List<Playlist> playlists = const [
    Playlist(
      id: 'made',
      name: 'My playlist',
      creatorId: 'user',
      creator: 'Listener',
      count: 4,
    ),
    Playlist(
      id: 'saved',
      name: 'Saved playlist',
      subscribed: true,
      creatorId: 'other',
      creator: 'Other',
      count: 2,
    ),
    Playlist(
      id: 'likes',
      name: 'Liked songs',
      specialType: 5,
      creatorId: 'user',
      count: 2,
    ),
  ];
  Future<List<Playlist>> Function(String)? onPlaylists;
  Future<Set<String>> Function(String)? onLiked;
  Future<List<Song>> Function(List<String>)? onDetails;
  Future<void> Function(String, bool)? onLike;
  final playlistRequests = <String>[];
  final likedRequests = <String>[];
  final detailRequests = <List<String>>[];
  final mutations = <(String, bool)>[];
  @override
  Future<List<Playlist>> userPlaylists(String userId) {
    playlistRequests.add(userId);
    return onPlaylists?.call(userId) ?? Future.value(playlists);
  }

  @override
  Future<Set<String>> likedSongIds(String userId) {
    likedRequests.add(userId);
    return onLiked?.call(userId) ?? Future.value({...liked});
  }

  @override
  Future<List<Song>> songDetails(List<String> ids) {
    detailRequests.add(ids.toList());
    return onDetails?.call(ids) ??
        Future.value([for (final id in ids) song(id)]);
  }

  @override
  Future<void> setSongLiked(String songId, bool value) async {
    mutations.add((songId, value));
    await onLike?.call(songId, value);
    if (value) {
      liked = {songId, ...liked};
    } else {
      liked.remove(songId);
    }
  }

  Song song(String id) =>
      Song(id: id, name: 'Library song $id', artist: 'Artist');
}
