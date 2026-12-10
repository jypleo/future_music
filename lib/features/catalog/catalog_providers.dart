import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/models/catalog.dart';
import '../../core/models/music.dart';

final catalogRepositoryProvider = Provider<CatalogRepository>(
  (ref) => ref.watch(repositoryProvider) as CatalogRepository,
  dependencies: [repositoryProvider],
);
final artistPageProvider = FutureProvider.autoDispose
    .family<ArtistPage, String>(
      (ref, id) {
        ref.watch(accountProvider);
        return ref.watch(catalogRepositoryProvider).artist(id);
      },
      dependencies: [accountProvider, catalogRepositoryProvider],
      retry: (_, _) => null,
    );
final albumPageProvider = FutureProvider.autoDispose.family<AlbumPage, String>(
  (ref, id) {
    ref.watch(accountProvider);
    return ref.watch(catalogRepositoryProvider).album(id);
  },
  dependencies: [accountProvider, catalogRepositoryProvider],
  retry: (_, _) => null,
);
final latestArtistSongsProvider = FutureProvider.autoDispose
    .family<List<Song>, String>(
      (ref, id) {
        ref.watch(accountProvider);
        return ref.watch(catalogRepositoryProvider).artistLatestSongs(id);
      },
      dependencies: [accountProvider, catalogRepositoryProvider],
      retry: (_, _) => null,
    );

class ArtistAlbumsState {
  const ArtistAlbumsState({
    this.albums = const [],
    this.offset = 0,
    this.hasMore = false,
    this.loadingMore = false,
    this.error,
  });
  final List<AlbumProfile> albums;
  final int offset;
  final bool hasMore;
  final bool loadingMore;
  final String? error;
}

final artistAlbumsProvider = AsyncNotifierProvider.autoDispose
    .family<ArtistAlbumsController, ArtistAlbumsState, String>(
      ArtistAlbumsController.new,
      dependencies: [accountProvider, catalogRepositoryProvider],
      retry: (_, _) => null,
    );

class ArtistAlbumsController extends AsyncNotifier<ArtistAlbumsState> {
  ArtistAlbumsController(this.id);
  final String id;
  int _generation = 0;
  @override
  Future<ArtistAlbumsState> build() async {
    ref.watch(accountProvider);
    final generation = ++_generation;
    ref.onDispose(() => _generation++);
    final page = await ref.watch(catalogRepositoryProvider).artistAlbums(id);
    if (!ref.mounted || generation != _generation) {
      throw const MusicFailure('会话已更改，请重新操作');
    }
    return ArtistAlbumsState(
      albums: page.albums,
      offset: page.nextOffset,
      hasMore: page.hasMore && page.nextOffset > 0 && page.albums.isNotEmpty,
    );
  }

  Future<void> loadMore() async {
    final before = state.value;
    if (before == null ||
        state.isLoading ||
        before.loadingMore ||
        !before.hasMore) {
      return;
    }
    final generation = _generation;
    state = AsyncData(
      ArtistAlbumsState(
        albums: before.albums,
        offset: before.offset,
        hasMore: before.hasMore,
        loadingMore: true,
      ),
    );
    try {
      final page = await ref
          .read(catalogRepositoryProvider)
          .artistAlbums(id, offset: before.offset);
      if (!ref.mounted || generation != _generation) return;
      final merged = {for (final album in before.albums) album.id: album};
      final oldCount = merged.length;
      for (final album in page.albums) {
        merged.putIfAbsent(album.id, () => album);
      }
      state = AsyncData(
        ArtistAlbumsState(
          albums: merged.values.toList(),
          offset: page.nextOffset,
          hasMore:
              page.hasMore &&
              page.nextOffset > before.offset &&
              merged.length > oldCount,
        ),
      );
    } catch (error) {
      if (!ref.mounted || generation != _generation) return;
      state = AsyncData(
        ArtistAlbumsState(
          albums: before.albums,
          offset: before.offset,
          hasMore: before.hasMore,
          error: error is MusicFailure ? error.message : '专辑暂时无法加载，请重试',
        ),
      );
    }
  }
}
