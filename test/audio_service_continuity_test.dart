import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/playback/audio_adapter.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';

import 'quality_test_support.dart';

void main() {
  // Natural completion previously published paused and dropped the Android foreground service before resolving the next URL.
  test('automatic next keeps the media service playing while resolving', () async {
    final repository = QualityRepository();
    final engine = QualityEngine();
    final player = PlaybackCoordinator(repository, engine);
    final handler = MusicAudioHandler(player);
    addTearDown(() async {
      await handler.dispose();
      await player.dispose();
    });
    await player.playSongs(qualitySongs);
    await settleQuality();
    final next = Completer<StreamSource>();
    repository.respond = (_, _) => next.future;
    final states = <bool>[];
    final subscription = handler.playbackState.listen(
      (state) => states.add(state.playing),
    );
    addTearDown(subscription.cancel);
    engine.publish(completed: true);
    await settleQuality();
    expect(player.state.index, 1);
    expect(player.state.loading, isTrue);
    expect(
      handler.playbackState.value.processingState,
      AudioProcessingState.buffering,
    );
    expect(
      handler.playbackState.value.playing,
      isTrue,
      reason:
          'Background URL requests need the existing foreground media service',
    );
    expect(states, everyElement(isTrue));
    next.complete(qualitySource(player.state.preferredQuality, song: '2'));
    await settleQuality();
    expect(player.state.playing, isTrue);
    expect(handler.playbackState.value.playing, isTrue);
    expect(states, everyElement(isTrue));
  });

  // A user pause during loading must still release foreground status, and resuming the pending request must restore it.
  test(
    'pause and resume during loading update the media service immediately',
    () async {
      final repository = QualityRepository();
      final engine = QualityEngine();
      final player = PlaybackCoordinator(repository, engine);
      final handler = MusicAudioHandler(player);
      addTearDown(() async {
        await handler.dispose();
        await player.dispose();
      });
      await player.playSongs(qualitySongs);
      final pending = Completer<StreamSource>();
      repository.respond = (_, _) => pending.future;
      final change = player.next();
      await settleQuality();
      expect(handler.playbackState.value.playing, isTrue);
      await handler.pause();
      expect(handler.playbackState.value.playing, isFalse);
      expect(player.state.loading, isTrue);
      await handler.play();
      expect(handler.playbackState.value.playing, isTrue);
      await handler.pause();
      pending.complete(qualitySource(player.state.preferredQuality, song: '2'));
      await change;
      await settleQuality();
      expect(engine.playing, isFalse);
      expect(handler.playbackState.value.playing, isFalse);
    },
  );

  // Ending a sequential queue or a failed URL must genuinely stop service playback instead of retaining a wake lock.
  test(
    'queue end and final URL failure release media service playback',
    () async {
      final repository = QualityRepository();
      final engine = QualityEngine();
      final player = PlaybackCoordinator(repository, engine);
      final handler = MusicAudioHandler(player);
      addTearDown(() async {
        await handler.dispose();
        await player.dispose();
      });
      player.setRepeat(RepeatMode.sequence);
      await player.playSongs([qualitySongs.first]);
      engine.publish(completed: true);
      await settleQuality();
      expect(handler.playbackState.value.playing, isFalse);
      repository.respond = (_, _) async =>
          throw const MusicFailure('Unavailable');
      await player.playSongs(qualitySongs);
      await settleQuality();
      expect(player.state.error, isNotNull);
      expect(handler.playbackState.value.playing, isFalse);
      await handler.stop();
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.idle,
      );
    },
  );

  // A real engine pause outside an internal transition remains a pause, including headset removal and audio focus loss.
  test('external engine pause does not keep media service playing', () async {
    final engine = QualityEngine();
    final player = PlaybackCoordinator(QualityRepository(), engine);
    final handler = MusicAudioHandler(player);
    addTearDown(() async {
      await handler.dispose();
      await player.dispose();
    });
    await player.playSongs(qualitySongs);
    await engine.pause();
    expect(handler.playbackState.value.playing, isFalse);
  });

  // 正常线性播放进度滴答不应每 200ms 重复广播系统 PlaybackState，仅在跳转或状态变更时广播。
  test(
    'continuous position ticks are coalesced while seeks publish immediately',
    () async {
      var now = DateTime.utc(2026, 11, 27, 12, 0, 0);
      final engine = QualityEngine();
      final player = PlaybackCoordinator(QualityRepository(), engine);
      final handler = MusicAudioHandler(player, clock: () => now);
      addTearDown(() async {
        await handler.dispose();
        await player.dispose();
      });
      await player.playSongs(qualitySongs);
      await settleQuality();

      final updates = <Duration>[];
      final subscription = handler.playbackState
          .skip(1)
          .listen((state) => updates.add(state.updatePosition));
      addTearDown(subscription.cancel);

      for (var step = 1; step <= 5; step++) {
        now = now.add(const Duration(milliseconds: 200));
        engine.position = Duration(milliseconds: 200 * step);
        engine.publish();
      }
      await settleQuality();
      expect(updates, isEmpty);

      await player.seek(const Duration(seconds: 45));
      await settleQuality();
      expect(updates, [const Duration(seconds: 45)]);
    },
  );
}
