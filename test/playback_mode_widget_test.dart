import 'dart:async';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/app/app.dart';
import 'package:mygo_music_mobile/app/providers.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';
import 'package:mygo_music_mobile/core/widgets/music_widgets.dart';

import 'quality_test_support.dart';
import 'playback_restore_test_support.dart';

void main() {
  // Changing modes from the real player and its queue must preserve paused audio, while random back/forward follows the same chosen song.
  testWidgets(
    'player and queue mode sheets change navigation without restarting audio',
    (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = MemoryPlaybackStore();
      final engine = QualityEngine();
      final player = restoringPlayer(store, engine: engine);
      await player.playSongs(qualitySongs);
      await player.seek(const Duration(seconds: 34));
      await player.pause();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playerProvider.overrideWithValue(player),
            repositoryProvider.overrideWithValue(QualityRepository()),
            accountProvider.overrideWith((_) async => null),
            discoverProvider.overrideWith((_) async => const DiscoverFeed()),
          ],
          child: const MusicApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(MiniPlayer));
      await tester.pumpAndSettle();
      for (final mode in [
        RepeatMode.sequence,
        RepeatMode.one,
        RepeatMode.queue,
        RepeatMode.shuffle,
      ]) {
        await tester.tap(find.byKey(const ValueKey('playback-mode')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('mode-${mode.name}')));
        await tester.pumpAndSettle();
        expect(player.state.repeat, mode);
        expect(player.state.position.inSeconds, 34);
        expect(player.state.playing, isFalse);
        expect(engine.loaded.length, 1);
      }
      await tester.tap(find.byTooltip('下一首'));
      await tester.pumpAndSettle();
      expect(player.state.index, 1);
      await tester.tap(find.byTooltip('上一首'));
      await tester.pumpAndSettle();
      expect(player.state.index, 0);
      await tester.tap(find.byTooltip('下一首'));
      await tester.pumpAndSettle();
      expect(player.state.index, 1);
      await tester.tap(find.byTooltip('播放队列').last);
      await tester.pumpAndSettle();
      expect(find.byType(QueueSheet), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('playback-mode')).hitTestable(),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mode-sequence')));
      await tester.pumpAndSettle();
      expect(player.state.repeat, RepeatMode.sequence);
      expect(find.byType(QueueSheet), findsOneWidget);
      await player.pause();
      final restored = restoringPlayer(store);
      await restored.restore();
      expect(restored.state.repeat, RepeatMode.sequence);
      expect(restored.state.index, 1);
      expect(restored.state.playing, isFalse);
      await tester.pumpWidget(const SizedBox());
      unawaited(player.dispose());
      unawaited(restored.dispose());
    },
  );

  // Dismissing a mode chooser must be a no-op, including when entered from a restored paused queue before audio loads.
  testWidgets(
    'dismissing the mode sheet keeps the restored queue and its position',
    (tester) async {
      final engine = QualityEngine();
      final store = MemoryPlaybackStore()..value = savedPlayback();
      final player = restoringPlayer(store, engine: engine);
      await player.restore();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playerProvider.overrideWithValue(player),
            repositoryProvider.overrideWithValue(QualityRepository()),
            accountProvider.overrideWith((_) async => null),
            discoverProvider.overrideWith((_) async => const DiscoverFeed()),
          ],
          child: const MusicApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('播放队列'));
      await tester.pumpAndSettle();
      final queue = player.state.queue;
      await tester.tap(
        find.byKey(const ValueKey('playback-mode')).hitTestable(),
      );
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(player.state.repeat, RepeatMode.one);
      expect(identical(player.state.queue, queue), isTrue);
      expect(player.state.position.inSeconds, 53);
      expect(engine.loaded, isEmpty);
      expect(find.byType(QueueSheet), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      unawaited(player.dispose());
    },
  );
}
