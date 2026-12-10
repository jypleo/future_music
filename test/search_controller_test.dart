import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/providers.dart';
import 'package:mygo_music_mobile/core/models/music.dart';

import 'search_test_support.dart';

Future<ProviderContainer> setup(SearchFake repo) async {
  final container = ProviderContainer(
    overrides: [
      repositoryProvider.overrideWithValue(repo),
      accountProvider.overrideWith((_) async => null),
    ],
  );
  addTearDown(container.dispose);
  await container.read(accountProvider.future);
  return container;
}

void main() {
  // An old response must not replace a newer query, including after clearing the input.
  test('latest query and clear discard older responses', () async {
    final old = Completer<SearchPage>();
    final repo = SearchFake()
      ..onSearch = (q, _, _) async => q == 'old'
          ? old.future
          : const SearchPage(users: [Profile('2', 'new', null)], total: 1);
    final c = await setup(repo);
    final controller = c.read(searchProvider.notifier);
    final pending = controller.search('old');
    await controller.search('new', category: SearchCategory.users);
    old.complete(
      const SearchPage(
        songs: [Song(id: '1', name: 'old', artist: '')],
        total: 1,
      ),
    );
    await pending;
    expect(c.read(searchProvider).query, 'new');
    expect(c.read(searchProvider).page.users.single.id, '2');
    final late = Completer<SearchPage>();
    repo.onSearch = (_, _, _) => late.future;
    final cleared = controller.search('pending');
    await controller.search('');
    late.complete(const SearchPage(total: 1));
    await cleared;
    expect(c.read(searchProvider).query, isEmpty);
    expect(c.read(searchProvider).page.length, 0);
  });

  // Switching categories isolates late responses, reuses completed tabs, and retains the kind for the next query.
  test('category switches retain query and isolate responses', () async {
    final repo = SearchFake();
    final c = await setup(repo);
    final controller = c.read(searchProvider.notifier);
    await controller.search('山');
    final late = Completer<SearchPage>();
    repo.onSearch = (_, kind, _) async => kind == SearchCategory.artists
        ? late.future
        : const SearchPage(
            albums: [SearchAlbum(id: '21', name: '专辑')],
            total: 1,
          );
    final artist = controller.selectCategory(SearchCategory.artists);
    await controller.selectCategory(SearchCategory.albums);
    late.complete(
      const SearchPage(
        artists: [SearchArtist(id: '11', name: '歌手')],
        total: 1,
      ),
    );
    await artist;
    expect(c.read(searchProvider).category, SearchCategory.albums);
    expect(c.read(searchProvider).page.artists, isEmpty);
    await controller.selectCategory(SearchCategory.songs);
    expect(repo.searches.length, 3);
    expect(c.read(searchProvider).songs, hasLength(2));
    await controller.selectCategory(SearchCategory.albums);
    await controller.search('新关键词');
    expect(repo.searches.last, ('新关键词', SearchCategory.albums, 0));
  });

  // Failed pagination retains items and offset; duplicate boundaries advance by raw rows and empty pages stop loading.
  test(
    'pagination retries and terminates without cross-category data',
    () async {
      final repo = SearchFake();
      final c = await setup(repo);
      final controller = c.read(searchProvider.notifier);
      repo.onSearch = (_, _, offset) async => offset == 0
          ? const SearchPage(users: [Profile('1', '甲', null)], total: 8)
          : throw const MusicFailure('offline');
      await controller.search('山', category: SearchCategory.users);
      await controller.search('山', more: true);
      expect(c.read(searchProvider).page.users.single.id, '1');
      expect(c.read(searchProvider).offset, 1);
      expect(c.read(searchProvider).error, isNotNull);
      repo.onSearch = (_, _, _) async => const SearchPage(
        users: [Profile('1', '甲', null), Profile('2', '乙', null)],
        total: 8,
      );
      await controller.search('山', more: true);
      expect(repo.searches.last, ('山', SearchCategory.users, 1));
      expect(c.read(searchProvider).offset, 3);
      expect(c.read(searchProvider).page.users.map((u) => u.id), ['1', '2']);
      repo.onSearch = (_, _, _) async => const SearchPage(total: 8);
      await controller.search('山', more: true);
      expect(repo.searches.last.$3, 3);
      expect(c.read(searchProvider).hasMore, isFalse);
      final calls = repo.searches.length;
      await controller.search('山', more: true);
      expect(repo.searches.length, calls);
    },
  );

  // Account changes clear cached searches and discard requests from the previous session.
  test('account changes invalidate in-flight search', () async {
    final late = Completer<SearchPage>();
    final repo = SearchFake()..onSearch = (_, _, _) => late.future;
    final c = await setup(repo);
    final subscription = c.listen(searchProvider, (_, _) {});
    addTearDown(subscription.close);
    final pending = c.read(searchProvider.notifier).search('山');
    c.invalidate(accountProvider);
    await c.read(accountProvider.future);
    await c.pump();
    late.complete(const SearchPage(total: 99));
    await pending;
    expect(c.read(searchProvider).query, isEmpty);
    expect(c.read(searchProvider).total, 0);
  });
}
