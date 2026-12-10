import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/music.dart';
import '../core/models/music_platform.dart';
import 'platform_controller.dart';
export 'platform_controller.dart' show currentPlatformProvider;
export '../core/models/music_platform.dart' show MusicPlatform;
import '../core/network/netease_repository.dart';
import '../core/playback/playback_coordinator.dart';

// A detail page may browse another source without changing the application mode.
final contentPlatformProvider = Provider<MusicPlatform>(
  (ref) => ref.watch(currentPlatformProvider),
  dependencies: [currentPlatformProvider],
);

final repositoryForPlatformProvider =
    Provider.family<MusicRepository, MusicPlatform>((ref, platform) {
      final controller = ref.watch(platformControllerProvider);
      if (controller != null) return controller.repositories[platform]!;
      return ref.watch(repositoryProvider);
    }, dependencies: [repositoryProvider]);

final repositoryProvider = Provider<MusicRepository>((ref) {
  final platform = ref.watch(contentPlatformProvider);
  final controller = ref.watch(platformControllerProvider);
  if (controller == null) throw UnimplementedError();
  return controller.repositories[platform]!;
}, dependencies: [contentPlatformProvider]);
final platformRepositoryProvider = Provider<PlatformRepository>((ref) {
  final repository = ref.watch(repositoryProvider);
  return repository is PlatformRepository
      ? repository
      : ref.watch(neteaseProvider);
}, dependencies: [repositoryProvider, neteaseProvider]);
final neteaseProvider = Provider<NeteaseRepository>(
  (ref) => ref.watch(repositoryProvider) as NeteaseRepository,
  dependencies: [repositoryProvider],
);
final commentsRepositoryProvider = Provider<CommentRepository>(
  (ref) => ref.watch(repositoryProvider) as CommentRepository,
  dependencies: [repositoryProvider],
);
final libraryRepositoryProvider = Provider<LibraryRepository>(
  (ref) => ref.watch(repositoryProvider) as LibraryRepository,
  dependencies: [repositoryProvider],
);
final playerProvider = Provider<PlaybackCoordinator>(
  (ref) => throw UnimplementedError(),
);
final playbackProvider = StreamProvider<PlaybackSnapshot>((ref) async* {
  final player = ref.watch(playerProvider);
  yield player.state;
  yield* player.changes;
});
final discoverProvider = FutureProvider<DiscoverFeed>((ref) async {
  // Watching the session invalidates the entire feed after login or logout.
  ref.watch(currentPlatformProvider);
  final account = ref.watch(accountProvider);
  Profile? profile;
  try {
    profile = account.isLoading
        ? await ref.watch(accountProvider.future)
        : account.requireValue;
  } catch (_) {
    // Public sections remain available if account verification fails.
  }
  if (!ref.mounted) throw const MusicFailure('会话已更改，请重新操作');
  return ref.watch(_discoverForAccountProvider(profile?.id).future);
}, dependencies: [accountProvider, _discoverForAccountProvider]);
final _discoverForAccountProvider = FutureProvider.autoDispose
    .family<DiscoverFeed, String?>((ref, accountId) {
      return ref
          .watch(repositoryProvider)
          .discover(personalized: accountId != null);
    }, dependencies: [repositoryProvider]);
void refreshDiscovery(WidgetRef ref) {
  ref.invalidate(_discoverForAccountProvider);
  ref.invalidate(discoverProvider);
}

final accountProvider = FutureProvider<Profile?>(
  (ref) => ref.watch(platformRepositoryProvider).account(),
  dependencies: [platformRepositoryProvider],
  retry: (_, _) => null,
);
final userPlaylistsProvider = FutureProvider<List<Playlist>>(
  (ref) async {
    final profile = await ref.watch(accountProvider.future);
    if (profile == null) return [];
    if (!ref.mounted) throw const MusicFailure('会话已更改，请重新操作');
    return ref.watch(libraryRepositoryProvider).userPlaylists(profile.id);
  },
  dependencies: [accountProvider, libraryRepositoryProvider],
  retry: (_, _) => null,
);
final likedSongsProvider =
    AsyncNotifierProvider<LikedSongsController, Set<String>>(
      LikedSongsController.new,
      dependencies: [
        accountProvider,
        libraryRepositoryProvider,
        userPlaylistsProvider,
      ],
      retry: (_, _) => null,
    );

class _LikeIntent {
  _LikeIntent(this.confirmed, this.desired, this.originalIndex);
  bool confirmed;
  bool desired;
  final int? originalIndex;
  late Future<void> future;
}

class LikedSongsController extends AsyncNotifier<Set<String>> {
  final _pending = <String, _LikeIntent>{};
  Map<String, Song> _playlistSongs = const {};
  int _scope = 0;
  @override
  Future<Set<String>> build() async {
    final scope = ++_scope;
    _pending.clear();
    _playlistSongs = const {};
    ref.onDispose(() => _scope++);
    final profile = await ref.watch(accountProvider.future);
    if (profile == null) return <String>{};
    _checkScope(scope);
    final repository = ref.watch(libraryRepositoryProvider);
    if (repository is NeteaseRepository) {
      final liked = await repository.likedPlaylistSongs(profile.id);
      _checkScope(scope);
      _playlistSongs = liked.songs;
      return liked.ids;
    }
    final ids = await repository.likedSongIds(profile.id);
    _checkScope(scope);
    return ids;
  }

  void _checkScope(int scope) {
    if (!ref.mounted || scope != _scope) {
      throw const MusicFailure('会话已更改，请重新操作');
    }
  }

  Future<List<Song>> songDetails(List<String> ids) async {
    final scope = _scope;
    final tracks = _playlistSongs;
    final repository = ref.read(libraryRepositoryProvider);
    if (tracks.isEmpty) {
      final details = await repository.songDetails(ids);
      _checkScope(scope);
      return details;
    }
    final missingIds = ids.where((id) => !tracks.containsKey(id)).toList();
    final details = missingIds.isEmpty
        ? const <Song>[]
        : await repository.songDetails(missingIds);
    _checkScope(scope);
    final byId = {for (final song in details) song.id: song};
    return [for (final id in ids) ?(tracks[id] ?? byId[id])];
  }

  // 新喜欢的歌曲插入集合最前面；回滚已存在的喜欢状态时恢复原相对位置。
  void _setLiked(String songId, bool liked, {int? index}) {
    final current = state.value;
    if (!liked) {
      state = AsyncData({...current ?? const <String>{}}..remove(songId));
      return;
    }
    if (index == null || current == null) {
      state = AsyncData({songId, ...?current});
      return;
    }
    final list = current.where((id) => id != songId).toList();
    list.insert(index.clamp(0, list.length), songId);
    state = AsyncData(list.toSet());
  }

  Future<void> toggle(String songId) async {
    final scope = _scope;
    final profile = await ref.read(accountProvider.future);
    if (scope != _scope || !ref.mounted) return;
    if (profile == null) throw const MusicFailure('请先登录音乐账号');
    await future;
    if (scope != _scope || !ref.mounted) return;
    final current = state.requireValue;
    final wasLiked = current.contains(songId);
    final desired = !wasLiked;
    final pending = _pending[songId];
    final originalIndex = pending != null
        ? pending.originalIndex
        : (wasLiked ? current.toList().indexOf(songId) : null);
    _setLiked(songId, desired, index: originalIndex);
    if (pending != null) {
      pending.desired = desired;
      return pending.future;
    }
    final intent = _LikeIntent(wasLiked, desired, originalIndex);
    _pending[songId] = intent;
    intent.future = _synchronize(songId, intent, scope);
    return intent.future;
  }

  Future<void> _synchronize(
    String songId,
    _LikeIntent intent,
    int scope,
  ) async {
    bool active() => ref.mounted && scope == _scope;
    try {
      while (active() && intent.desired != intent.confirmed) {
        final target = intent.desired;
        try {
          await ref
              .read(libraryRepositoryProvider)
              .setSongLiked(songId, target);
          if (!active()) return;
          intent.confirmed = target;
        } catch (_) {
          if (!active()) return;
          if (intent.desired != intent.confirmed) {
            _setLiked(songId, intent.confirmed, index: intent.originalIndex);
            rethrow;
          }
          return;
        }
      }
    } finally {
      if (active()) {
        _pending.remove(songId);
        ref.invalidate(userPlaylistsProvider);
      }
    }
  }
}

final lyricsProvider = FutureProvider.family<List<LyricLine>, String>(
  (ref, id) async {
    ref.watch(currentPlatformProvider);
    // Public lyrics need no login, but an account change must invalidate timing.
    ref.watch(accountProvider.select((account) => account.value?.id));
    final lyrics = await ref
        .watch(repositoryForPlatformProvider(platformForId(id)))
        .lyrics(id);
    return parseLyrics(lyrics.lrc, yrc: lyrics.yrc);
  },
  dependencies: [accountProvider, repositoryForPlatformProvider],
  retry: (_, _) => null,
);

class PlatformSearchState {
  const PlatformSearchState({
    this.page = const SearchPage(),
    this.offset = 0,
    this.hasMore = false,
    this.error,
  });
  final SearchPage page;
  final int offset;
  final bool hasMore;
  final String? error;
}

class SearchState {
  const SearchState({
    this.query = '',
    this.category = SearchCategory.songs,
    this.platform,
    this.pages = const {},
    this.page = const SearchPage(),
    this.offset = 0,
    this.hasMore = false,
    this.loading = false,
    this.error,
  });
  final String query;
  final SearchCategory category;
  // null selects both platforms, independently of the application mode.
  final MusicPlatform? platform;
  final Map<MusicPlatform, PlatformSearchState> pages;
  final SearchPage page;
  final int offset;
  final bool hasMore;
  final bool loading;
  final String? error;
  List<Song> get songs => page.songs;
  int get total => page.total;
}

final searchProvider = NotifierProvider<SearchController, SearchState>(
  SearchController.new,
  dependencies: [accountProvider, repositoryProvider],
);

class SearchController extends Notifier<SearchState> {
  int _generation = 0;
  final _cache = <(MusicPlatform?, SearchCategory), SearchState>{};

  @override
  SearchState build() {
    ref.watch(currentPlatformProvider);
    ref.watch(accountProvider);
    _generation++;
    _cache.clear();
    ref.onDispose(() => _generation++);
    return const SearchState();
  }

  Future<void> selectCategory(SearchCategory category) =>
      _select(state.platform, category);

  Future<void> selectPlatform(MusicPlatform? platform) =>
      _select(platform, state.category);

  Future<void> _select(MusicPlatform? platform, SearchCategory category) async {
    if (platform == state.platform && category == state.category) return;
    _generation++;
    final cached = _cache[(platform, category)];
    if (cached != null && cached.query == state.query) {
      state = cached;
      return;
    }
    await search(
      state.query,
      category: category,
      platform: platform,
      switching: true,
    );
  }

  Future<void> search(
    String input, {
    bool more = false,
    bool retryFailed = false,
    SearchCategory? category,
    MusicPlatform? platform,
    bool switching = false,
  }) async {
    final query = input.trim();
    final kind = category ?? state.category;
    final selected = switching ? platform : state.platform;
    if (more &&
        (state.loading ||
            !state.hasMore ||
            query != state.query ||
            kind != state.category)) {
      return;
    }
    final generation = ++_generation;
    if (!more && !switching) _cache.clear();
    if (query.isEmpty) {
      state = SearchState(category: kind, platform: selected);
      return;
    }
    final before = more
        ? state.pages
        : const <MusicPlatform, PlatformSearchState>{};
    final pages = {...before};
    final runtime = ref.read(platformControllerProvider);
    final Map<MusicPlatform, MusicRepository> repositories =
        runtime?.repositories ??
        {ref.read(currentPlatformProvider): ref.read(repositoryProvider)};
    final targets = selected == null ? repositories.keys.toList() : [selected];
    final pending = targets
        .where(
          (platform) =>
              !more ||
              before[platform]?.error != null ||
              (!retryFailed && before[platform]?.hasMore == true),
        )
        .toSet();

    List<T> interleave<T>(Iterable<List<T>> lists) {
      final rows = lists.toList();
      final result = <T>[];
      for (var index = 0; rows.any((row) => row.length > index); index++) {
        for (final row in rows) {
          if (row.length > index) result.add(row[index]);
        }
      }
      return result;
    }

    void publish() {
      if (!ref.mounted || generation != _generation) return;
      final slices = [
        for (final platform in targets)
          if (pages[platform] != null) pages[platform]!,
      ];
      final merged = SearchPage(
        songs: interleave(slices.map((s) => s.page.songs)),
        artists: interleave(slices.map((s) => s.page.artists)),
        albums: interleave(slices.map((s) => s.page.albums)),
        playlists: interleave(slices.map((s) => s.page.playlists)),
        users: interleave(slices.map((s) => s.page.users)),
        total: slices.fold(0, (total, s) => total + s.page.total),
      );
      state = SearchState(
        query: query,
        category: kind,
        platform: selected,
        pages: Map.unmodifiable(pages),
        page: merged,
        offset: slices.fold(0, (total, s) => total + s.offset),
        hasMore: slices.any((s) => s.hasMore || s.error != null),
        loading: pending.isNotEmpty,
        error:
            pending.isEmpty &&
                slices.isNotEmpty &&
                slices.every((s) => s.error != null)
            ? slices.map((s) => s.error!).join('；')
            : null,
      );
      if (pending.isEmpty) _cache[(selected, kind)] = state;
    }

    publish();
    await Future.wait([
      for (final platform in pending.toList())
        () async {
          final previous = before[platform] ?? const PlatformSearchState();
          try {
            final repository = repositories[platform];
            if (repository == null) throw const MusicFailure('该音乐平台暂不可用');
            final page = await repository.search(
              query,
              category: kind,
              offset: previous.offset,
            );
            if (!ref.mounted || generation != _generation) return;
            List<T> merge<T>(
              List<T> old,
              List<T> next,
              String Function(T) id,
            ) => {
              for (final item in [...old, ...next]) id(item): item,
            }.values.toList();
            final merged = SearchPage(
              songs: merge(previous.page.songs, page.songs, (s) => s.id),
              artists: merge(previous.page.artists, page.artists, (s) => s.id),
              albums: merge(previous.page.albums, page.albums, (s) => s.id),
              playlists: merge(
                previous.page.playlists,
                page.playlists,
                (s) => s.id,
              ),
              users: merge(previous.page.users, page.users, (s) => s.id),
              total: page.total,
            );
            final offset = previous.offset + page.consumedCount;
            pages[platform] = PlatformSearchState(
              page: merged,
              offset: offset,
              hasMore:
                  page.length > 0 &&
                  merged.length > previous.page.length &&
                  offset < page.total,
            );
          } catch (error) {
            if (!ref.mounted || generation != _generation) return;
            pages[platform] = PlatformSearchState(
              page: previous.page,
              offset: previous.offset,
              hasMore: previous.hasMore,
              error: error is MusicFailure ? error.message : '搜索暂时不可用，请重试',
            );
          }
          pending.remove(platform);
          publish();
        }(),
    ]);
  }
}
