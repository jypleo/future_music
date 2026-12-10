import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/platform_controller.dart';
import 'package:mygo_music_mobile/app/providers.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/storage/recent_history.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';

import 'aggregate_search_test_support.dart';
import 'quality_test_support.dart';
import 'recent_history_test.dart' show MemoryRecentStore;

void main() {
  late AggregateRepository wy, qq;
  late QualityEngine engine;
  late PlaybackCoordinator player;
  late PlatformController runtime;
  late ProviderContainer container;
  late List<MusicRepository> officials;
  setUp(() async {
    wy = AggregateRepository(MusicPlatform.netease);
    qq = AggregateRepository(MusicPlatform.qq);
    engine = QualityEngine();
    officials = [];
    player = PlaybackCoordinator(
      wy,
      engine,
      streamResolver:
          (
            official,
            song,
            quality, {
            load,
            isCurrent,
            failedSourceIds = const {},
          }) async {
            officials.add(official);
            final source = await official.stream(song.id, quality: quality);
            if (isCurrent?.call() == false) throw const MusicFailure('changed');
            await load?.call(source);
            return source;
          },
    );
    runtime = PlatformController(
      repositories: {MusicPlatform.netease: wy, MusicPlatform.qq: qq},
      player: player,
      current: MusicPlatform.netease,
      playback: {},
    );
    container = ProviderContainer(
      overrides: [
        platformControllerProvider.overrideWithValue(runtime),
        playerProvider.overrideWithValue(player),
      ],
    );
    container.listen(searchProvider, (_, _) {});
    await container.read(accountProvider.future);
    await container.pump();
  });
  tearDown(() async {
    container.dispose();
    await runtime.dispose();
    await player.dispose();
  });

  // Both catalogs start together, expose fast results immediately and keep identical numeric suffixes distinct.
  test(
    'aggregate results stream in and paginate each catalog independently',
    () async {
      final delayed = Completer<SearchPage>();
      qq.onSearch = (_, _, offset) => offset == 0
          ? delayed.future
          : Future.value(
              SearchPage(songs: [qq.song('2'), qq.song('3')], total: 6),
            );
      wy.onSearch = (_, _, offset) async => offset == 0
          ? SearchPage(songs: [wy.song('1')], rawCount: 3, total: 4)
          : SearchPage(songs: [wy.song('4')], total: 4);
      final controller = container.read(searchProvider.notifier);
      final loading = controller.search('query');
      await settleQuality();
      expect(wy.searches, [('query', SearchCategory.songs, 0)]);
      expect(qq.searches, [('query', SearchCategory.songs, 0)]);
      expect(container.read(searchProvider).songs.map((s) => s.id), ['1']);
      expect(container.read(searchProvider).loading, isTrue);
      delayed.complete(
        SearchPage(songs: [qq.song('1'), qq.song('2')], total: 6),
      );
      await loading;
      expect(container.read(searchProvider).songs.map((s) => s.id), [
        '1',
        'qq:1',
        'qq:2',
      ]);
      await controller.search('query', more: true);
      expect(wy.searches.last.$3, 3);
      expect(qq.searches.last.$3, 2);
      expect(container.read(searchProvider).songs.map((s) => s.id), [
        '1',
        'qq:1',
        '4',
        'qq:2',
        'qq:3',
      ]);
      expect(
        container.read(searchProvider).pages[MusicPlatform.netease]!.hasMore,
        isFalse,
      );
      await controller.search('query', more: true);
      expect(wy.searches.length, 2);
      expect(qq.searches.last.$3, 4);
    },
  );

  // A failed platform leaves the other catalog usable and retries at its own unchanged offset.
  test(
    'partial failure retains successful results and retries the failed source',
    () async {
      qq.onSearch = (_, _, _) async => throw const MusicFailure('offline');
      final controller = container.read(searchProvider.notifier);
      await controller.search('query');
      expect(container.read(searchProvider).error, isNull);
      expect(container.read(searchProvider).songs.map((s) => s.id), ['1', '2']);
      expect(
        container.read(searchProvider).pages[MusicPlatform.qq]!.error,
        'offline',
      );
      qq.onSearch = null;
      await controller.search('query', more: true);
      expect(qq.searches.last.$3, 0);
      expect(wy.searches.length, 1);
      expect(container.read(searchProvider).songs, hasLength(4));
      expect(
        container
            .read(searchProvider)
            .pages
            .values
            .every((s) => s.error == null),
        isTrue,
      );
    },
  );

  // Switching platform filters or queries must invalidate both platforms' old requests without changing global mode.
  test(
    'late aggregate requests cannot overwrite platform filters or new queries',
    () async {
      final late = Completer<SearchPage>();
      wy.onSearch = (_, _, _) => late.future;
      final controller = container.read(searchProvider.notifier);
      final old = controller.search('old');
      await controller.selectPlatform(MusicPlatform.qq);
      await controller.search('new');
      late.complete(SearchPage(songs: [wy.song('old')], total: 1));
      await old;
      expect(container.read(searchProvider).query, 'new');
      expect(container.read(searchProvider).songs.map((s) => s.id), [
        'qq:1',
        'qq:2',
      ]);
      expect(wy.searches.length, 1);
      expect(runtime.current, MusicPlatform.netease);
      expect(container.read(repositoryProvider), same(wy));
    },
  );

  // Mixed queue completion selects each song's official adapter, including the adapter passed into third-party resolution.
  test('mixed queue and source resolver select adapters per song', () async {
    await player.playSongs([qq.song('1'), wy.song('2')]);
    expect(officials.single, same(qq));
    engine.publish(completed: true);
    await settleQuality();
    expect(player.state.song!.id, '2');
    expect(officials.last, same(wy));
    expect(wy.calls.where((s) => s.startsWith('stream:')), ['stream:2']);
    expect(qq.calls.where((s) => s.startsWith('stream:')), ['stream:qq:1']);
    expect(runtime.current, MusicPlatform.netease);
  });

  // A foreign account change invalidates a pending foreign stream before it can load or resume audio.
  test('foreign credential change cancels late playback', () async {
    final started = Completer<void>(), finish = Completer<StreamSource>();
    qq.onStream = (_, _) {
      started.complete();
      return finish.future;
    };
    final playing = player.playSongs([qq.song('1')]);
    await started.future;
    qq.onPlaybackScopeChanged?.call('qq:new-account');
    finish.complete(qualitySource(player.state.preferredQuality));
    await playing;
    await settleQuality();
    expect(engine.loaded, isEmpty);
    expect(engine.playing, isFalse);
    expect(player.state.queue, isEmpty);
    expect(runtime.current, MusicPlatform.netease);
  });

  // Cross-platform listens update only the song's own history and preserve namespaced IDs through storage restoration.
  test('mixed history routes actual listening to the song platform', () async {
    var elapsed = Duration.zero;
    final wyStore = MemoryRecentStore(), qqStore = MemoryRecentStore();
    final wyHistory = RecentHistory(wyStore, 'wy', elapsed: () => elapsed);
    final qqHistory = RecentHistory(qqStore, 'qq', elapsed: () => elapsed);
    player.recentHistory = wyHistory;
    player.historyForSong = (song) =>
        song.id.startsWith('qq:') ? qqHistory : wyHistory;
    await player.playSongs([qq.song('1'), wy.song('2')]);
    elapsed += const Duration(seconds: 5);
    engine.publish();
    await player.next();
    elapsed += const Duration(seconds: 5);
    engine.publish();
    await player.checkpoint();
    expect(wyHistory.state.entries.single.song.id, '2');
    expect(qqHistory.state.entries.single.song.id, 'qq:1');
    expect(jsonDecode(qqStore.value!)['entries'].single['songId'], 'qq:1');
    final restored = RecentHistory(qqStore, 'qq');
    await restored.restore();
    expect(restored.state.entries.single.song.id, 'qq:1');
    await player.stop();
    player.recentHistory = null;
    player.historyForSong = null;
    await wyHistory.dispose();
    await qqHistory.dispose();
    await restored.dispose();
  });
}
