import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';

import 'quality_test_support.dart';

void main() {
  // Volume changes clamp to the supported range and ignore nonfinite input without altering queue, transport or position.
  test(
    'volume clamps inputs and mute restores the last audible level',
    () async {
      final engine = QualityEngine();
      final saved = <double>[];
      final player = PlaybackCoordinator(
        QualityRepository(),
        engine,
        saveVolume: (v) async => saved.add(v),
      );
      addTearDown(player.dispose);
      await player.playSongs(qualitySongs);
      await player.seek(const Duration(seconds: 42));
      final before = player.state;
      await player.setVolume(.37);
      await player.toggleMute();
      expect(engine.volume, 0);
      expect(player.state.playing, isTrue);
      await player.toggleMute();
      expect(engine.volume, .37);
      await player.setVolume(-2);
      expect(engine.volume, 0);
      await player.setVolume(8);
      expect(engine.volume, 1);
      final calls = engine.volumes.length;
      for (final value in [
        double.nan,
        double.infinity,
        double.negativeInfinity,
      ]) {
        await player.setVolume(value);
      }
      expect(engine.volumes.length, calls);
      expect(saved, [.37, 0, .37, 0, 1]);
      expect(player.state.queue, same(before.queue));
      expect(player.state.position, before.position);
      expect(engine.loaded, hasLength(1));
      await player.pause();
      await player.setVolume(.6);
      expect(engine.playing, isFalse);
    },
  );

  // A slow first volume command must not leave the engine or saved preference at an older drag position.
  test(
    'rapid volume updates coalesce behind an active native command',
    () async {
      final engine = QualityEngine();
      final started = Completer<void>(), finish = Completer<void>();
      engine.beforeVolume = (v) async {
        if (v == .2) {
          started.complete();
          await finish.future;
        }
      };
      final saved = <double>[];
      final player = PlaybackCoordinator(
        QualityRepository(),
        engine,
        saveVolume: (v) async => saved.add(v),
      );
      addTearDown(player.dispose);
      final first = player.setVolume(.2);
      await started.future;
      final middle = player.setVolume(.4);
      final last = player.setVolume(.8);
      expect(player.state.volume, .8);
      finish.complete();
      await Future.wait([first, middle, last]);
      expect(engine.volumes, [.2, .8]);
      expect(engine.volume, .8);
      expect(saved, [.8]);
    },
  );

  // Engine failure rolls back only the current volume intent and leaves audio running; stale failures cannot roll back a newer choice.
  test('volume failure is isolated from playback and newer intents', () async {
    final engine = QualityEngine();
    final player = PlaybackCoordinator(QualityRepository(), engine);
    addTearDown(player.dispose);
    await player.playSongs(qualitySongs);
    await player.setVolume(.4);
    engine.beforeVolume = (_) async => throw StateError('native failure');
    await player.setVolume(.8);
    expect(player.state.volume, .4);
    expect(player.state.volumeError, isNotNull);
    expect(player.state.error, isNull);
    expect(engine.playing, isTrue);

    final started = Completer<void>(), finish = Completer<void>();
    engine.beforeVolume = (v) async {
      if (v == .2) {
        started.complete();
        await finish.future;
        throw StateError('old native failure');
      }
    };
    final old = player.setVolume(.2);
    await started.future;
    final latest = player.setVolume(.6);
    finish.complete();
    await Future.wait([old, latest]);
    expect(player.state.volume, .6);
    expect(engine.volume, .6);
    expect(player.state.volumeError, isNull);
    expect(engine.playing, isTrue);
  });

  // Saving failure leaves the successfully applied engine volume intact and retry can save without restarting audio.
  test(
    'volume save failure retains applied sound level and can retry',
    () async {
      final engine = QualityEngine();
      var fail = true;
      double? saved;
      final player = PlaybackCoordinator(
        QualityRepository(),
        engine,
        saveVolume: (v) async {
          if (fail) throw StateError('disk unavailable');
          saved = v;
        },
      );
      addTearDown(player.dispose);
      await player.playSongs(qualitySongs);
      await player.setVolume(.3);
      expect(engine.volume, .3);
      expect(player.state.volume, .3);
      expect(player.state.volumeError, isNotNull);
      expect(player.state.error, isNull);
      fail = false;
      await player.setVolume(.3);
      expect(saved, .3);
      expect(player.state.volumeError, isNull);
      expect(engine.loaded, hasLength(1));
    },
  );

  // Changing tracks, replacing catalog adapters, clearing a session and starting a new queue must retain the shared engine volume.
  test('volume survives song platform and account transitions', () async {
    final engine = QualityEngine();
    final player = PlaybackCoordinator(QualityRepository(), engine);
    addTearDown(player.dispose);
    await player.setVolume(.45);
    await player.playSongs(qualitySongs);
    await player.next();
    expect(player.state.volume, .45);
    await player.switchRepository(QualityRepository());
    expect(player.state.volume, .45);
    await player.changeScope('other-account');
    await player.playSongs(qualitySongs);
    expect(player.state.volume, .45);
    expect(engine.volume, .45);
    expect(engine.volumes, [.45]);
  });
}
