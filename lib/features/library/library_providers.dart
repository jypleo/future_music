import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/models/music.dart';
import '../../core/storage/recent_history.dart';

class LibraryPlaylists {
  LibraryPlaylists(List<Playlist> playlists, String userId) {
    for (final playlist in playlists) {
      final owned =
          !playlist.subscribed &&
          (playlist.creatorId.isEmpty || playlist.creatorId == userId);
      if (playlist.isLikedSongs && owned) {
        liked = playlist;
      } else if (owned) {
        created.add(playlist);
      } else {
        collected.add(playlist);
      }
    }
  }
  Playlist? liked;
  final created = <Playlist>[];
  final collected = <Playlist>[];
}

final recentHistoryProvider = Provider<RecentHistory?>((ref) {
  ref.watch(currentPlatformProvider);
  return ref.watch(playerProvider).recentHistory;
});
final recentPlaysProvider = StreamProvider<RecentHistoryState>((ref) async* {
  final history = ref.watch(recentHistoryProvider);
  yield history?.state ?? const RecentHistoryState();
  if (history != null) yield* history.changes;
});

class LikedLibraryState {
  const LikedLibraryState({
    this.songs = const [],
    this.total = 0,
    this.offset = 0,
    this.loadingMore = false,
    this.error,
  });
  final List<Song> songs;
  final int total;
  final int offset;
  final bool loadingMore;
  final String? error;
  bool get hasMore => offset < total;
}

final likedLibraryProvider =
    AsyncNotifierProvider.autoDispose<
      LikedLibraryController,
      LikedLibraryState
    >(
      LikedLibraryController.new,
      dependencies: [likedSongsProvider, libraryRepositoryProvider],
      retry: (_, _) => null,
    );

class LikedLibraryController extends AsyncNotifier<LikedLibraryState> {
  int _generation = 0;
  List<String> _ids = [];
  @override
  Future<LikedLibraryState> build() async {
    final generation = ++_generation;
    ref.onDispose(() => _generation++);
    final ids = (await ref.watch(likedSongsProvider.future)).toList();
    if (!ref.mounted || generation != _generation) {
      throw const MusicFailure('会话已更改，请重新操作');
    }
    final repository = ref.watch(libraryRepositoryProvider);
    final songs = ids.isEmpty
        ? <Song>[]
        : await repository.songDetails(ids.take(100).toList());
    if (generation == _generation && ref.mounted) _ids = ids;
    return LikedLibraryState(
      songs: songs,
      total: ids.length,
      offset: ids.length.clamp(0, 100),
    );
  }

  Future<void> loadMore() async {
    final previous = state.value;
    if (previous == null ||
        previous.loadingMore ||
        !previous.hasMore ||
        state.isLoading) {
      return;
    }
    final generation = _generation;
    state = AsyncData(
      LikedLibraryState(
        songs: previous.songs,
        total: previous.total,
        offset: previous.offset,
        loadingMore: true,
      ),
    );
    try {
      final ids = _ids.skip(previous.offset).take(100).toList();
      final songs = await ref.read(libraryRepositoryProvider).songDetails(ids);
      if (!ref.mounted || generation != _generation) return;
      state = AsyncData(
        LikedLibraryState(
          songs: [...previous.songs, ...songs],
          total: previous.total,
          offset: previous.offset + ids.length,
        ),
      );
    } catch (error) {
      if (!ref.mounted || generation != _generation) return;
      state = AsyncData(
        LikedLibraryState(
          songs: previous.songs,
          total: previous.total,
          offset: previous.offset,
          error: error is MusicFailure ? error.message : '歌曲暂时无法加载，请重试',
        ),
      );
    }
  }
}
