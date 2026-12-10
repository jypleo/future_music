import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/app.dart';
import 'package:mygo_music_mobile/app/providers.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/widgets/music_widgets.dart';
import 'package:mygo_music_mobile/core/storage/playback_store.dart';
import 'package:mygo_music_mobile/features/now_playing/seek_bar.dart';

import 'quality_test_support.dart';
import 'playback_restore_test_support.dart';

void main() {
  // The restored mini/full player must remain silent until a real play tap and retain a seek made before loading audio.
  testWidgets('restored queue opens, seeks and resumes from the UI', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = MemoryPlaybackStore()..value = savedPlayback();
    final repository = QualityRepository();
    final engine = QualityEngine();
    final player = restoringPlayer(
      store,
      repository: repository,
      engine: engine,
    );
    await player.restore();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playerProvider.overrideWithValue(player),
          repositoryProvider.overrideWithValue(repository),
          accountProvider.overrideWith((_) async => null),
          discoverProvider.overrideWith((_) async => const DiscoverFeed()),
        ],
        child: const MusicApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MiniPlayer), findsOneWidget);
    expect(engine.loaded, isEmpty);
    await tester.tap(find.byType(MiniPlayer));
    await tester.pumpAndSettle();
    final seek = find.descendant(
      of: find.byType(PlaybackSeekBar),
      matching: find.byType(Slider),
    );
    await tester.tapAt(tester.getRect(seek).center);
    await tester.pumpAndSettle();
    final position = player.state.position;
    expect(position.inSeconds, greaterThan(70));
    expect(engine.loaded, isEmpty);
    await tester.tap(find.byIcon(Icons.play_arrow_rounded).hitTestable());
    await tester.pumpAndSettle();
    expect(player.state.playing, isTrue);
    expect(engine.position, position);
    expect(repository.requests.length, 1);
    expect(player.state.index, 1);
    await tester.pumpWidget(const SizedBox());
    unawaited(player.dispose());
  });

  // Going inactive must checkpoint the current progress even when it has not reached the periodic write interval.
  testWidgets(
    'application background transition checkpoints sub-interval progress',
    (tester) async {
      final store = MemoryPlaybackStore();
      final engine = QualityEngine();
      final player = restoringPlayer(store, engine: engine);
      await player.playSongs(qualitySongs);
      await player.persistence!.flush();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playerProvider.overrideWithValue(player),
            accountProvider.overrideWith((_) async => null),
            discoverProvider.overrideWith((_) async => const DiscoverFeed()),
          ],
          child: const MusicApp(),
        ),
      );
      await tester.pumpAndSettle();
      engine.position = const Duration(seconds: 3);
      engine.publish();
      await tester.pump();
      expect(
        PlaybackRecord.decode(store.value!).snapshot.position,
        Duration.zero,
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await player.persistence!.flush();
      expect(
        PlaybackRecord.decode(store.value!).snapshot.position.inSeconds,
        3,
      );
      expect(player.state.playing, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox());
      unawaited(player.dispose());
    },
  );
}
