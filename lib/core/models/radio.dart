import 'music.dart';

enum RadioMode {
  recommended('DEFAULT', '推荐'),
  familiar('FAMILIAR', '熟悉'),
  explore('EXPLORE', '探索'),
  heart('', '心动模式');

  const RadioMode(this.apiValue, this.label);
  final String apiValue;
  final String label;
  bool get isFm => this != heart;
  String get title => isFm ? '私人 FM · $label' : label;
}

abstract interface class RadioRepository {
  Future<List<Song>> personalFm(RadioMode mode);
  Future<void> trashFm(String songId);
  Future<List<Song>> heartSongs({
    required String songId,
    required String startSongId,
    required String playlistId,
  });
}

typedef RadioFeed = Future<List<Song>> Function(String lastSongId);

class RadioStart {
  const RadioStart({
    required this.songs,
    required this.feed,
    this.continueSongId,
    this.trash,
  });
  final List<Song> songs;
  final RadioFeed feed;
  final String? continueSongId;
  final Future<void> Function(String songId)? trash;
}

class RadioPlayback {
  const RadioPlayback({
    this.mode,
    this.pending,
    this.fetching = false,
    this.trashing = false,
    this.error,
  });
  final RadioMode? mode;
  final RadioMode? pending;
  final bool fetching;
  final bool trashing;
  final String? error;
  bool get active => mode != null;
  bool get busy => pending != null || trashing;
}
