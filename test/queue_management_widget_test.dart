import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/app.dart';
import 'package:mygo_music_mobile/app/providers.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';
import 'package:mygo_music_mobile/core/widgets/music_widgets.dart';

import 'playback_restore_test_support.dart';
import 'quality_test_support.dart';
import 'queue_management_test.dart' show queueSongs, entryIds, currentId;

Future<void> mountQueueApp(
  WidgetTester tester,
  PlaybackCoordinator player,
) async {
  tester.view.physicalSize = const Size(430, 932);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        playerProvider.overrideWithValue(player),
        repositoryProvider.overrideWithValue(QualityRepository()),
        accountProvider.overrideWith((_) async => null),
        discoverProvider.overrideWith(
          (_) async => const DiscoverFeed(dailySongs: queueSongs),
        ),
      ],
      child: const MusicApp(),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  // Song-menu taps must enqueue without triggering the row's play action or replacing the existing queue.
  testWidgets(
    'daily song actions add next and append without interrupting audio',
    (tester) async {
      final engine = QualityEngine();
      final player = restoringPlayer(MemoryPlaybackStore(), engine: engine);
      await player.playSongs([queueSongs.first]);
      final active = currentId(player);
      await player.seek(const Duration(seconds: 22));
      await player.pause();
      await mountQueueApp(tester, player);
      final context = tester.element(find.byType(MiniPlayer));
      ProviderScope.containerOf(context).read(routerProvider).push('/daily');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('song-actions-2')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('song-play-next')));
      await tester.pumpAndSettle();
      expect(player.state.queue.map((e) => e.song.id), ['1', '2']);
      await tester.tap(find.byKey(const ValueKey('song-actions-3')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('song-append')));
      await tester.pumpAndSettle();
      expect(player.state.queue.map((e) => e.song.id), ['1', '2', '3']);
      expect(currentId(player), active);
      expect(player.state.position.inSeconds, 22);
      expect(player.state.playing, isFalse);
      expect(engine.loaded.length, 1);
      await tester.pumpWidget(const SizedBox());
      unawaited(player.dispose());
    },
  );

  // Dragging by the handle and choosing next/removal must target entry identity and leave a paused current song undisturbed.
  testWidgets('queue supports drag sorting move-next and exact removal', (
    tester,
  ) async {
    final engine = QualityEngine();
    final player = restoringPlayer(MemoryPlaybackStore(), engine: engine);
    await player.playSongs(queueSongs, index: 1);
    final ids = entryIds(player);
    await player.seek(const Duration(seconds: 19));
    await player.pause();
    await mountQueueApp(tester, player);
    await tester.tap(find.byTooltip('播放队列'));
    await tester.pumpAndSettle();
    final start = tester.getCenter(
      find.byKey(ValueKey('queue-drag-${ids[3]}')),
    );
    final end = tester.getCenter(find.byKey(ValueKey('queue-drag-${ids[0]}')));
    final gesture = await tester.startGesture(start);
    await tester.pump();
    await gesture.moveTo(end);
    await tester.pump(const Duration(milliseconds: 300));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(entryIds(player), [ids[3], ids[0], ids[1], ids[2]]);
    expect(currentId(player), ids[1]);
    await tester.tap(find.byKey(ValueKey('queue-actions-${ids[3]}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('下一首播放'));
    await tester.pumpAndSettle();
    expect(entryIds(player), [ids[0], ids[1], ids[3], ids[2]]);
    await tester.tap(find.byKey(ValueKey('queue-actions-${ids[0]}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('从队列移除'));
    await tester.pumpAndSettle();
    expect(entryIds(player), [ids[1], ids[3], ids[2]]);
    expect(player.state.position.inSeconds, 19);
    expect(engine.loaded.length, 1);
    expect(player.state.playing, isFalse);
    await tester.tap(find.byKey(ValueKey('queue-actions-${ids[1]}')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('从队列移除'));
    await tester.pumpAndSettle();
    expect(currentId(player), ids[3]);
    expect(player.state.position, Duration.zero);
    expect(engine.loaded.length, 1);
    await tester.tap(find.byKey(ValueKey('queue-entry-${ids[2]}')));
    await tester.pumpAndSettle();
    expect(currentId(player), ids[2]);
    expect(engine.playing, isTrue);
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  });

  // Cancelling clear preserves the queue; confirming stops audio, clears disk, and keeps the empty panel usable.
  testWidgets('clear confirmation controls stop and durable queue removal', (
    tester,
  ) async {
    final store = MemoryPlaybackStore();
    final engine = QualityEngine();
    final player = restoringPlayer(store, engine: engine);
    await player.playSongs(queueSongs);
    await mountQueueApp(tester, player);
    await tester.tap(find.byTooltip('播放队列'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('清空队列'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(player.state.queue.length, 4);
    expect(engine.playing, isTrue);
    await tester.tap(find.byTooltip('清空队列'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-clear-queue')));
    await tester.pumpAndSettle();
    expect(player.state.queue, isEmpty);
    expect(engine.uri, isNull);
    expect(store.value, isNull);
    expect(find.byType(QueueSheet), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  });
}
