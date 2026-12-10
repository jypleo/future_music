import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/providers.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/features/library/library_providers.dart';

import 'library_test_support.dart';
import 'quality_test_support.dart';

void main() {
  // Ownership and the API's special-type marker must identify liked/created/collected lists independently of their order or translated names.
  test('library groups playlist ownership and special liked lists', () {
    final result = LibraryPlaylists([
      const Playlist(id: 'saved', name: 'Saved', subscribed: true),
      const Playlist(id: 'made', name: 'Made', creatorId: 'user'),
      const Playlist(
        id: 'liked-by-other',
        name: 'Other likes',
        specialType: 5,
        creatorId: 'other',
        subscribed: true,
      ),
      const Playlist(
        id: 'mine',
        name: 'Any title',
        specialType: 5,
        creatorId: 'user',
      ),
      const Playlist(id: 'other', name: 'Other', creatorId: 'other'),
    ], 'user');
    expect(result.liked!.id, 'mine');
    expect(result.created.map((e) => e.id), ['made']);
    expect(result.collected.map((e) => e.id), [
      'saved',
      'liked-by-other',
      'other',
    ]);
  });

  // Paging must advance by requested IDs rather than available rows, preserve prior rows on failure, and ignore duplicate load requests.
  test(
    'liked paging retries the same batch and skips unavailable metadata safely',
    () async {
      final repo = LibraryFake()..liked = {for (var i = 1; i <= 205; i++) '$i'};
      repo.onDetails = (ids) async =>
          ids.where((id) => int.parse(id) % 10 != 0).map(repo.song).toList();
      final container = ProviderContainer(
        overrides: [
          libraryRepositoryProvider.overrideWithValue(repo),
          accountProvider.overrideWith(
            (_) async => const Profile('user', 'Listener', null),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.listen(likedLibraryProvider, (_, _) {});
      var library = await container.read(likedLibraryProvider.future);
      expect(library.songs.length, 90);
      expect(library.offset, 100);
      repo.onDetails = (_) => Future.error(const MusicFailure('offline'));
      await container.read(likedLibraryProvider.notifier).loadMore();
      library = container.read(likedLibraryProvider).requireValue;
      expect(library.error, isNotNull);
      expect(library.songs.length, 90);
      expect(library.offset, 100);
      final response = Completer<List<Song>>();
      repo.onDetails = (_) => response.future;
      final loading = container.read(likedLibraryProvider.notifier).loadMore();
      await container.read(likedLibraryProvider.notifier).loadMore();
      expect(repo.detailRequests.length, 3);
      expect(repo.detailRequests.last.first, '101');
      expect(repo.detailRequests.last.length, 100);
      response.complete(repo.detailRequests.last.map(repo.song).toList());
      await loading;
      repo.onDetails = null;
      await container.read(likedLibraryProvider.notifier).loadMore();
      library = container.read(likedLibraryProvider).requireValue;
      expect(library.offset, 205);
      expect(library.hasMore, isFalse);
      expect(library.songs.last.id, '205');
      expect(
        library.songs.map((s) => s.id).toSet().length,
        library.songs.length,
      );
    },
  );

  // Account changes must discard old playlist and liked-metadata responses instead of revealing a previous listener's library.
  test(
    'late old-account library responses cannot replace a new account',
    () async {
      var profile = const Profile('old', 'Old', null);
      final oldPlaylists = Completer<List<Playlist>>();
      final oldDetails = Completer<List<Song>>();
      final repo = LibraryFake();
      repo.onPlaylists = (id) => id == 'old'
          ? oldPlaylists.future
          : Future.value([const Playlist(id: 'new', name: 'New')]);
      repo.onLiked = (id) async => id == 'old' ? {'11'} : {'22'};
      repo.onDetails = (ids) => ids.contains('11')
          ? oldDetails.future
          : Future.value(ids.map(repo.song).toList());
      final container = ProviderContainer(
        overrides: [
          libraryRepositoryProvider.overrideWithValue(repo),
          accountProvider.overrideWith((_) async => profile),
        ],
      );
      addTearDown(container.dispose);
      container.listen(userPlaylistsProvider, (_, _) {});
      container.listen(likedLibraryProvider, (_, _) {});
      await container.read(likedSongsProvider.future);
      await settleQuality();
      expect(repo.detailRequests.single, ['11']);
      profile = const Profile('new', 'New', null);
      container.invalidate(accountProvider);
      await container.read(accountProvider.future);
      await container.pump();
      expect(
        (await container.read(userPlaylistsProvider.future)).single.id,
        'new',
      );
      expect(
        (await container.read(likedLibraryProvider.future)).songs.single.id,
        '22',
      );
      oldPlaylists.complete([const Playlist(id: 'old', name: 'Old')]);
      oldDetails.complete([repo.song('11')]);
      await container.pump();
      expect(
        container.read(userPlaylistsProvider).requireValue.single.id,
        'new',
      );
      expect(
        container.read(likedLibraryProvider).requireValue.songs.single.id,
        '22',
      );
    },
  );

  // Rapid toggles must converge to the final UI intent even if the first network mutation has not returned yet.
  test(
    'like toggles serialize final intent and isolate rollback per song',
    () async {
      final repo = LibraryFake()..liked = {};
      final container = ProviderContainer(
        overrides: [
          libraryRepositoryProvider.overrideWithValue(repo),
          accountProvider.overrideWith(
            (_) async => const Profile('user', 'Listener', null),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container.read(likedSongsProvider.future);
      final firstWrite = Completer<void>();
      repo.onLike = (id, _) => id == '1' ? firstWrite.future : Future.value();
      final first = container.read(likedSongsProvider.notifier).toggle('1');
      await settleQuality();
      final second = container.read(likedSongsProvider.notifier).toggle('1');
      await settleQuality();
      expect(
        container.read(likedSongsProvider).requireValue.contains('1'),
        isFalse,
      );
      expect(repo.mutations, [('1', true)]);
      firstWrite.complete();
      await Future.wait([first, second]);
      expect(repo.mutations, [('1', true), ('1', false)]);
      expect(repo.liked.contains('1'), isFalse);
      final fail = Completer<void>();
      repo.onLike = (id, _) => id == '1' ? fail.future : Future.value();
      final failing = container.read(likedSongsProvider.notifier).toggle('1');
      final caught = expectLater(failing, throwsA(isA<MusicFailure>()));
      await settleQuality();
      await container.read(likedSongsProvider.notifier).toggle('2');
      fail.completeError(const MusicFailure('write failed'));
      await caught;
      expect(container.read(likedSongsProvider).requireValue, {'2'});
    },
  );

  // A mutation that finishes after logout must not repopulate guest state or trigger requests for personal lists.
  test(
    'logout fences pending likes and guests make no personal requests',
    () async {
      Profile? profile = const Profile('user', 'Listener', null);
      final repo = LibraryFake()..liked = {};
      final response = Completer<void>();
      repo.onLike = (_, _) => response.future;
      final container = ProviderContainer(
        overrides: [
          libraryRepositoryProvider.overrideWithValue(repo),
          accountProvider.overrideWith((_) async => profile),
        ],
      );
      addTearDown(container.dispose);
      container.listen(likedSongsProvider, (_, _) {});
      await container.read(likedSongsProvider.future);
      final toggling = container.read(likedSongsProvider.notifier).toggle('1');
      await settleQuality();
      profile = null;
      container.invalidate(accountProvider);
      await container.read(accountProvider.future);
      await container.read(likedSongsProvider.future);
      response.complete();
      await toggling;
      expect(container.read(likedSongsProvider).requireValue, isEmpty);
      expect(await container.read(userPlaylistsProvider.future), isEmpty);
      expect(repo.playlistRequests, isEmpty);
      expect(repo.likedRequests, ['user']);
      await expectLater(
        container.read(likedSongsProvider.notifier).toggle('2'),
        throwsA(isA<MusicFailure>()),
      );
    },
  );

  // 新点击喜欢的歌曲必须插入喜欢列表最前面（即使原列表超过首屏 100 首），取消喜欢失败回滚时恢复原位置。
  test('newly liked songs prepend to the front of liked library and preserve order on rollback', () async {
    final repo = LibraryFake()..liked = {for (var i = 1; i <= 105; i++) '$i'};
    final container = ProviderContainer(
      overrides: [
        libraryRepositoryProvider.overrideWithValue(repo),
        accountProvider.overrideWith(
          (_) async => const Profile('user', 'Listener', null),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(likedLibraryProvider, (_, _) {});
    var library = await container.read(likedLibraryProvider.future);
    expect(library.songs.first.id, '1');
    expect(library.songs.length, 100);

    await container.read(likedSongsProvider.notifier).toggle('999');
    library = await container.read(likedLibraryProvider.future);
    expect(container.read(likedSongsProvider).requireValue.first, '999');
    expect(library.songs.first.id, '999');
    expect(library.total, 106);

    // 取消第 3 首（'2'）失败时，回滚后仍保持在原索引位置而非跳到最前面。
    repo.onLike = (_, _) => Future.error(const MusicFailure('write failed'));
    await expectLater(
      container.read(likedSongsProvider.notifier).toggle('2'),
      throwsA(isA<MusicFailure>()),
    );
    expect(container.read(likedSongsProvider).requireValue.take(4).toList(), [
      '999',
      '1',
      '2',
      '3',
    ]);
  });
}
