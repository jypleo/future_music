import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/app.dart';
import 'package:mygo_music_mobile/app/providers.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';
import 'package:mygo_music_mobile/core/widgets/music_widgets.dart';
import 'package:mygo_music_mobile/features/discover/daily_screen.dart';
import 'package:mygo_music_mobile/features/discover/discover_screen.dart';
import 'package:mygo_music_mobile/features/now_playing/lyrics_view.dart';
import 'package:mygo_music_mobile/features/now_playing/player_screen.dart';
import 'package:mygo_music_mobile/features/playlist/playlist_screen.dart';

import 'quality_test_support.dart';

Future<
  ({
    ProviderContainer container,
    PlaybackCoordinator player,
    QualityEngine engine,
  })
>
startApp(WidgetTester tester, {bool captureFrames = false}) async {
  tester.view.physicalSize = const Size(430, 932);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final repository = QualityRepository();
  final engine = QualityEngine();
  final player = PlaybackCoordinator(repository, engine);
  await player.playSongs(qualitySongs);
  await player.seek(const Duration(seconds: 42));
  final container = ProviderContainer(
    overrides: [
      repositoryProvider.overrideWithValue(repository),
      playerProvider.overrideWithValue(player),
      accountProvider.overrideWith((_) async => null),
      discoverProvider.overrideWith(
        (_) async => const DiscoverFeed(dailySongs: qualitySongs),
      ),
      for (final song in qualitySongs)
        lyricsProvider(song.id).overrideWith(
          (_) async => List.generate(
            60,
            (i) => LyricLine(Duration(seconds: i * 10), 'Lyric line $i'),
          ),
        ),
    ],
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    unawaited(player.dispose());
  });
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: captureFrames
          ? const RepaintBoundary(child: MusicApp())
          : const MusicApp(),
    ),
  );
  await tester.pumpAndSettle();
  return (container: container, player: player, engine: engine);
}

Future<void> edgeBack(WidgetTester tester) async {
  await tester.timedDragFrom(
    const Offset(4, 300),
    const Offset(360, 0),
    const Duration(milliseconds: 500),
  );
  await tester.pumpAndSettle();
}

void main() {
  // The player used a fullscreen dialog, which silently disabled iOS interactive back; cancellation and completion must preserve audio.
  testWidgets(
    'iOS player edge back can cancel or return without touching playback',
    (tester) async {
      final app = await startApp(tester);
      await tester.tap(find.byType(MiniPlayer));
      await tester.pumpAndSettle();
      expect(find.byType(PlayerScreen), findsOneWidget);
      final gesture = await tester.startGesture(const Offset(4, 300));
      await gesture.moveBy(
        const Offset(65, 0),
        timeStamp: const Duration(milliseconds: 400),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await gesture.up(timeStamp: const Duration(milliseconds: 900));
      await tester.pumpAndSettle();
      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(app.container.read(routerProvider).canPop(), isTrue);
      await edgeBack(tester);
      expect(find.byType(PlayerScreen), findsNothing);
      expect(app.container.read(routerProvider).canPop(), isFalse);
      expect(app.player.state.song?.id, '1');
      expect(app.player.state.queue.map((entry) => entry.song.id), ['1', '2']);
      expect(app.player.state.position, const Duration(seconds: 42));
      expect(app.player.state.playing, isTrue);
      expect(app.engine.loaded.length, 1);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  // Route back must leave the existing cover swipe and vertical lyric scroll gestures working independently.
  testWidgets('iOS cover flings and lyric scrolling do not pop the player', (
    tester,
  ) async {
    final app = await startApp(tester);
    await tester.tap(find.byType(MiniPlayer));
    await tester.pumpAndSettle();
    final artwork = find.byKey(const ValueKey('player-artwork'));
    await tester.fling(artwork, const Offset(-160, 0), 800);
    await tester.pumpAndSettle();
    expect(app.player.state.song?.id, '2');
    expect(find.byType(PlayerScreen), findsOneWidget);
    await tester.fling(artwork, const Offset(160, 0), 800);
    await tester.pumpAndSettle();
    expect(app.player.state.song?.id, '1');
    expect(find.byType(PlayerScreen), findsOneWidget);
    await tester.tap(artwork);
    await tester.pumpAndSettle();
    final lyrics = find.byKey(const ValueKey('lyrics-scroll'));
    final controller = tester.widget<ListView>(lyrics).controller!;
    final before = controller.offset;
    await tester.drag(lyrics, const Offset(0, -180));
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(before));
    expect(find.byType(LyricsPane), findsOneWidget);
    expect(find.byType(PlayerScreen), findsOneWidget);
    final loaded = app.engine.loaded.length;
    await edgeBack(tester);
    expect(find.byType(PlayerScreen), findsNothing);
    expect(app.engine.loaded.length, loaded);
    expect(app.player.state.song?.id, '1');
    expect(app.player.state.playing, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  // Implicit detail pages fell back to no-transition routes; back must pop each detail separately and leave the root intact.
  testWidgets(
    'iOS nested details return one level and the root stays reachable',
    (tester) async {
      final app = await startApp(tester);
      final router = app.container.read(routerProvider);
      await tester.tap(find.byType(DailyRecommendationCard));
      await tester.pumpAndSettle();
      expect(find.byType(DailyScreen), findsOneWidget);
      await tester.tap(find.byType(MiniPlayer));
      await tester.pumpAndSettle();
      await edgeBack(tester);
      expect(find.byType(DailyScreen), findsOneWidget);
      expect(find.byType(PlayerScreen), findsNothing);
      expect(router.canPop(), isTrue);
      await edgeBack(tester);
      expect(find.byType(DailyScreen), findsNothing);
      expect(router.canPop(), isFalse);
      unawaited(router.push('/playlist/p'));
      await tester.pumpAndSettle();
      expect(find.byType(PlaylistScreen), findsOneWidget);
      await edgeBack(tester);
      expect(find.byType(PlaylistScreen), findsNothing);
      expect(router.canPop(), isFalse);
      await edgeBack(tester);
      expect(find.byType(MainShell), findsOneWidget);
      expect(router.canPop(), isFalse);
      expect(app.player.state.playing, isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  // Android system back must dismiss the player and its source detail separately without stopping music.
  testWidgets('Android system back returns through the playback source', (
    tester,
  ) async {
    final app = await startApp(tester);
    await tester.tap(find.byType(DailyRecommendationCard));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(MiniPlayer));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(PlayerScreen), findsNothing);
    expect(find.byType(DailyScreen), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(DailyScreen), findsNothing);
    expect(app.container.read(routerProvider).canPop(), isFalse);
    expect(app.player.state.playing, isTrue);
    expect(app.player.state.song?.id, '1');
    expect(app.engine.loaded.length, 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
