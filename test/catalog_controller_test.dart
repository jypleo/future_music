import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/providers.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/models/catalog.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';
import 'package:mygo_music_mobile/core/storage/playback_store.dart';
import 'package:mygo_music_mobile/core/storage/recent_history.dart';
import 'package:mygo_music_mobile/features/catalog/catalog_providers.dart';

import 'catalog_test_support.dart';
import 'recent_history_test.dart' show MemoryRecentStore;
import 'playback_restore_test_support.dart' show recordTime;

void main() {
  // A failed next page keeps prior albums and retries the same offset; overlapping pages merge without duplicates and repeated pages terminate paging.
  test(
    'album pagination handles failures, duplicate requests and overlap',
    () async {
      final repo = CatalogFake();
      var failed = true;
      final blocked = Completer<AlbumListPage>();
      repo.onAlbums = (id, offset) async {
        if (offset == 0) {
          return AlbumListPage([catalogAlbum], hasMore: true, nextOffset: 30);
        }
        if (failed) {
          failed = false;
          throw const MusicFailure('offline');
        }
        return blocked.future;
      };
      final c = ProviderContainer(
        overrides: [
          catalogRepositoryProvider.overrideWithValue(repo),
          accountProvider.overrideWith((_) async => null),
        ],
      );
      addTearDown(c.dispose);
      await c.read(accountProvider.future);
      c.listen(artistAlbumsProvider('11'), (_, _) {});
      await c.read(artistAlbumsProvider('11').future);
      final controller = c.read(artistAlbumsProvider('11').notifier);
      await controller.loadMore();
      expect(c.read(artistAlbumsProvider('11')).requireValue.offset, 30);
      expect(c.read(artistAlbumsProvider('11')).requireValue.albums.length, 1);
      final next = controller.loadMore();
      await controller.loadMore();
      blocked.complete(
        AlbumListPage(
          [catalogAlbum, const AlbumProfile(id: '22', name: 'Second')],
          hasMore: true,
          nextOffset: 60,
        ),
      );
      await next;
      expect(repo.albumOffsets, [0, 30, 30]);
      expect(
        c.read(artistAlbumsProvider('11')).requireValue.albums.map((a) => a.id),
        ['21', '22'],
      );
      await controller.loadMore();
      expect(c.read(artistAlbumsProvider('11')).requireValue.hasMore, isFalse);
    },
  );

  // Old-account album pages must not replace a freshly loaded account even when the old request completes after the new one.
  test('late album page is isolated from account changes', () async {
    var profile = const Profile('one', 'First', null);
    final blocked = Completer<AlbumListPage>();
    final repo = CatalogFake()
      ..onAlbums = (_, offset) async => offset == 0
          ? AlbumListPage([catalogAlbum], hasMore: true, nextOffset: 30)
          : blocked.future;
    final c = ProviderContainer(
      overrides: [
        catalogRepositoryProvider.overrideWithValue(repo),
        accountProvider.overrideWith((_) async => profile),
      ],
    );
    addTearDown(c.dispose);
    await c.read(accountProvider.future);
    c.listen(artistAlbumsProvider('11'), (_, _) {});
    await c.read(artistAlbumsProvider('11').future);
    final old = c.read(artistAlbumsProvider('11').notifier).loadMore();
    profile = const Profile('two', 'Second', null);
    c.invalidate(accountProvider);
    await c.read(accountProvider.future);
    await c.read(artistAlbumsProvider('11').future);
    blocked.complete(
      const AlbumListPage(
        [AlbumProfile(id: 'old', name: 'Old')],
        hasMore: false,
        nextOffset: 60,
      ),
    );
    await old;
    expect(
      c.read(artistAlbumsProvider('11')).requireValue.albums.map((a) => a.id),
      ['21'],
    );
  });

  // Artist and album links must survive both queue and recent-history persistence while legacy snapshots without links stay readable.
  test(
    'catalog links survive storage and malformed optional links degrade safely',
    () async {
      final encoded = PlaybackRecord(
        'guest',
        PlaybackSnapshot(queue: [QueueEntry(1, catalogSongs[1])], index: 0),
        recordTime,
      ).encode();
      final restored = PlaybackRecord.decode(encoded).snapshot.song!;
      expect(restored.albumId, '21');
      expect(restored.artists.map((a) => a.id), ['11', '12']);
      final json = jsonDecode(encoded) as Map<String, dynamic>;
      final row = (json['entries'] as List).single as Map<String, dynamic>;
      row.remove('albumId');
      row.remove('artists');
      expect(
        PlaybackRecord.decode(jsonEncode(json)).snapshot.song!.artists,
        isEmpty,
      );
      row['artists'] = [
        {'id': '-1', 'name': 'Invalid'},
        {'id': '11', 'name': 'Valid'},
        {'id': '11', 'name': 'Duplicate'},
      ];
      row['albumId'] = [];
      final safe = PlaybackRecord.decode(jsonEncode(json)).snapshot.song!;
      expect(safe.albumId, isEmpty);
      expect(safe.artists.map((a) => a.id), ['11']);
      var tick = Duration.zero;
      final store = MemoryRecentStore();
      final history = RecentHistory(
        store,
        'guest',
        elapsed: () => tick,
        now: () => recordTime,
      );
      history.observe(
        PlaybackSnapshot(
          queue: [QueueEntry(1, catalogSongs[1])],
          index: 0,
          playing: true,
        ),
        generation: 1,
      );
      tick = const Duration(seconds: 5);
      history.observe(
        PlaybackSnapshot(
          queue: [QueueEntry(1, catalogSongs[1])],
          index: 0,
          playing: true,
        ),
        generation: 1,
      );
      await history.flush();
      final reloaded = RecentHistory(store, 'guest');
      await reloaded.restore();
      expect(reloaded.state.entries.single.song.artists.map((a) => a.id), [
        '11',
        '12',
      ]);
      expect(reloaded.state.entries.single.song.albumId, '21');
      await history.dispose();
      await reloaded.dispose();
    },
  );
}
