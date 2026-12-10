import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/core/models/audio_quality.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';
import 'package:mygo_music_mobile/core/storage/quality_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'quality_test_support.dart';

void main() {
  // Natural A→B playback stopped after one fallback failed; B must reach standard and C must retry the saved lossless preference.
  test('natural transitions exhaust lower qualities per song and restore the preference', () async {
    final repository = QualityRepository()
      ..respond = (id, quality) => id == '2' && quality != AudioQuality.standard
          ? Future.error(const MusicFailure('quality unavailable'))
          : Future.value(qualitySource(quality, song: id));
    final engine = QualityEngine();
    final saved = <AudioQuality>[];
    final player = PlaybackCoordinator(
      repository,
      engine,
      initialQuality: AudioQuality.lossless,
      saveQuality: (quality) async => saved.add(quality),
    );
    addTearDown(player.dispose);
    await player.playSongs([
      ...qualitySongs,
      const Song(id: '3', name: 'Song three', artist: 'Artist'),
    ]);
    engine.publish(completed: true);
    await settleQuality();
    expect(player.state.song?.id, '2');
    expect(repository.requests, [
      ('1', AudioQuality.lossless),
      ('2', AudioQuality.lossless),
      ('2', AudioQuality.exhigh),
      ('2', AudioQuality.higher),
      ('2', AudioQuality.standard),
    ]);
    expect(player.state.playing, isTrue);
    expect(player.state.error, isNull);
    expect(player.state.quality, 'standard');
    expect(player.state.preferredQuality, AudioQuality.lossless);
    expect(player.state.requestedQuality, AudioQuality.standard);
    engine.publish(completed: true);
    await settleQuality();
    expect(player.state.song?.id, '3');
    expect(player.state.playing, isTrue);
    expect(player.state.quality, 'lossless');
    expect(repository.requests.last, ('3', AudioQuality.lossless));
    expect(player.state.qualityError, isNull);
    expect(saved, isEmpty);
  });

  // Decoder failures at several levels must continue down to a source the engine can load.
  test('multiple decoder failures still reach standard playback', () async {
    final repository = QualityRepository();
    final engine = QualityEngine()
      ..beforeLoad = (uri) async {
        if (!uri.path.contains('standard')) {
          throw StateError('unsupported media');
        }
      };
    final player = PlaybackCoordinator(
      repository,
      engine,
      initialQuality: AudioQuality.lossless,
    );
    addTearDown(player.dispose);
    await player.playSongs(qualitySongs);
    expect(repository.requests.map((request) => request.$2), [
      AudioQuality.lossless,
      AudioQuality.exhigh,
      AudioQuality.higher,
      AudioQuality.standard,
    ]);
    expect(engine.loaded, hasLength(4));
    expect(player.state.playing, isTrue);
    expect(player.state.quality, 'standard');
    expect(player.state.error, isNull);
    expect(player.state.qualityError, isNotNull);
    expect(player.state.preferredQuality, AudioQuality.lossless);
  });

  for (final preferred in [
    AudioQuality.standard,
    AudioQuality.higher,
    AudioQuality.exhigh,
    AudioQuality.vivid,
  ]) {
    // MP3 preferences also downgrade, while special effects return to ordinary formats without trying unrelated effects.
    test('$preferred stops at the first playable lower quality', () async {
      final repository = QualityRepository()
        ..respond = (id, quality) => quality == AudioQuality.standard
            ? Future.value(qualitySource(quality, song: id))
            : Future.error(const MusicFailure('unavailable'));
      final player = PlaybackCoordinator(
        repository,
        QualityEngine(),
        initialQuality: preferred,
      );
      addTearDown(player.dispose);
      await player.playSongs(qualitySongs);
      final expected = switch (preferred) {
        AudioQuality.standard => [AudioQuality.standard],
        AudioQuality.higher => [AudioQuality.higher, AudioQuality.standard],
        AudioQuality.exhigh => [
          AudioQuality.exhigh,
          AudioQuality.higher,
          AudioQuality.standard,
        ],
        _ => [
          AudioQuality.vivid,
          AudioQuality.hires,
          AudioQuality.lossless,
          AudioQuality.exhigh,
          AudioQuality.higher,
          AudioQuality.standard,
        ],
      };
      expect(repository.requests.map((request) => request.$2), expected);
      expect(player.state.playing, isTrue);
      expect(player.state.quality, 'standard');
      expect(player.state.preferredQuality, preferred);
    });
  }

  // A mixed source/decode failure must become terminal only after standard has also failed.
  test('all qualities failing reports one terminal playback error', () async {
    final standard = Completer<StreamSource>();
    final reachedStandard = Completer<void>();
    final repository = QualityRepository()
      ..respond = (id, quality) {
        if (quality == AudioQuality.standard) {
          reachedStandard.complete();
          return standard.future;
        }
        if (quality == AudioQuality.exhigh) {
          return Future.error(const MusicFailure('no HQ source'));
        }
        return Future.value(qualitySource(quality, song: id));
      };
    final engine = QualityEngine()
      ..beforeLoad = (_) async => throw StateError('decode failed');
    final saved = <AudioQuality>[];
    final player = PlaybackCoordinator(
      repository,
      engine,
      initialQuality: AudioQuality.lossless,
      saveQuality: (quality) async => saved.add(quality),
    );
    addTearDown(player.dispose);
    final pending = player.playSongs(qualitySongs);
    await reachedStandard.future;
    expect(player.state.loading, isTrue);
    expect(player.state.error, isNull);
    standard.completeError(const MusicFailure('no playable source'));
    await pending;
    expect(repository.requests, [
      ('1', AudioQuality.lossless),
      ('1', AudioQuality.exhigh),
      ('1', AudioQuality.higher),
      ('1', AudioQuality.standard),
    ]);
    expect(player.state.error, 'no playable source');
    expect(player.state.loading, isFalse);
    expect(player.state.playing, isFalse);
    expect(engine.playCalls, 0);
    expect(player.state.song?.id, '1');
    expect(player.state.preferredQuality, AudioQuality.lossless);
    expect(saved, isEmpty);
  });

  // A fallback lookup must not block pause or lose a seek made while the next source is loading.
  test('pause and seek survive a pending fallback', () async {
    final fallback = Completer<StreamSource>();
    final reachedFallback = Completer<void>();
    final repository = QualityRepository()
      ..respond = (id, quality) {
        if (quality == AudioQuality.lossless) {
          return Future.error(const MusicFailure('lossless unavailable'));
        }
        reachedFallback.complete();
        return fallback.future;
      };
    final engine = QualityEngine();
    final player = PlaybackCoordinator(
      repository,
      engine,
      initialQuality: AudioQuality.lossless,
    );
    addTearDown(player.dispose);
    final pending = player.playSongs(qualitySongs);
    await reachedFallback.future;
    await player.pause();
    await player.seek(const Duration(seconds: 43));
    fallback.complete(qualitySource(AudioQuality.exhigh));
    await pending;
    expect(engine.playCalls, 0);
    expect(player.state.playing, isFalse);
    expect(engine.position.inSeconds, 43);
    expect(player.state.position.inSeconds, 43);
    expect(player.state.quality, 'exhigh');
  });

  for (final staleFails in [false, true]) {
    // An old fallback result must neither replace a newer song nor continue requesting lower qualities.
    test(
      'switching songs cancels a fallback (old failure: $staleFails)',
      () async {
        final fallback = Completer<StreamSource>();
        final reachedFallback = Completer<void>();
        final repository = QualityRepository()
          ..respond = (id, quality) {
            if (id == '2') {
              return Future.value(qualitySource(quality, song: id));
            }
            if (quality == AudioQuality.lossless) {
              return Future.error(const MusicFailure('unavailable'));
            }
            reachedFallback.complete();
            return fallback.future;
          };
        final engine = QualityEngine();
        final player = PlaybackCoordinator(
          repository,
          engine,
          initialQuality: AudioQuality.lossless,
        );
        addTearDown(player.dispose);
        final pending = player.playSongs(qualitySongs);
        await reachedFallback.future;
        await player.next();
        if (staleFails) {
          fallback.completeError(const MusicFailure('late failure'));
        } else {
          fallback.complete(qualitySource(AudioQuality.exhigh));
        }
        await pending;
        expect(repository.requests, [
          ('1', AudioQuality.lossless),
          ('1', AudioQuality.exhigh),
          ('2', AudioQuality.lossless),
        ]);
        expect(engine.loaded, [
          qualitySource(AudioQuality.lossless, song: '2').uri,
        ]);
        expect(player.state.song?.id, '2');
        expect(player.state.quality, 'lossless');
        expect(player.state.playing, isTrue);
        expect(player.state.error, isNull);
        expect(player.state.qualityError, isNull);
      },
    );
  }

  // Replacement resources can have slightly different durations, so restored progress must remain in bounds.
  test(
    'quality replacement clamps progress to the new media duration',
    () async {
      final engine = QualityEngine();
      final player = PlaybackCoordinator(QualityRepository(), engine);
      await player.playSongs(qualitySongs);
      await player.seek(const Duration(seconds: 43));
      engine.loadedDuration = const Duration(seconds: 40);
      await player.changeQuality(AudioQuality.lossless);
      expect(engine.position.inSeconds, 40);
      expect(player.state.position.inSeconds, 40);
      await player.dispose();
    },
  );

  // A saved advanced preference must not make every later song unplayable on an unsupported decoder.
  test('a new song falls back to lossless if hires cannot decode', () async {
    final repository = QualityRepository();
    final engine = QualityEngine()
      ..beforeLoad = (uri) async {
        if (uri.path.contains('hires')) {
          throw StateError('unsupported decoder');
        }
      };
    final player = PlaybackCoordinator(
      repository,
      engine,
      initialQuality: AudioQuality.hires,
    );
    await player.playSongs(qualitySongs);
    expect(repository.requests, [
      ('1', AudioQuality.hires),
      ('1', AudioQuality.lossless),
    ]);
    expect(player.state.playing, isTrue);
    expect(player.state.quality, 'lossless');
    expect(player.state.preferredQuality, AudioQuality.hires);
    expect(player.state.qualityError, isNotNull);
    await player.dispose();
  });
  // Replacing a source must resume at the same position and keep queue entry identity.
  test('quality changes retain queue, progress, playback intent and saved preference', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = QualityPreferences(
      await SharedPreferences.getInstance(),
    );
    final repository = QualityRepository();
    final engine = QualityEngine();
    final player = PlaybackCoordinator(
      repository,
      engine,
      saveQuality: preferences.save,
    );
    await player.playSongs(qualitySongs);
    await player.seek(const Duration(seconds: 43));
    final entry = player.state.queue.first.entryId;
    await player.changeQuality(AudioQuality.lossless);
    await settleQuality();
    expect(player.state.queue.first.entryId, entry);
    expect(player.state.index, 0);
    expect(engine.position, const Duration(seconds: 43));
    expect(player.state.playing, isTrue);
    expect(player.state.quality, 'lossless');
    expect(preferences.quality, AudioQuality.lossless);
    await player.next();
    expect(repository.requests.last, ('2', AudioQuality.lossless));
    await player.dispose();
  });

  // Pausing while a quality lookup is pending must prevent the new source from auto-playing.
  test(
    'a pause during quality resolution remains paused after replacement',
    () async {
      final repository = QualityRepository();
      final engine = QualityEngine();
      final player = PlaybackCoordinator(repository, engine);
      await player.playSongs(qualitySongs);
      final response = Completer<StreamSource>();
      repository.respond = (_, _) => response.future;
      final pending = player.changeQuality(AudioQuality.hires);
      await player.seek(const Duration(seconds: 61));
      await player.pause();
      final playCalls = engine.playCalls;
      response.complete(qualitySource(AudioQuality.hires));
      await pending;
      expect(engine.position, const Duration(seconds: 61));
      expect(engine.playCalls, playCalls);
      expect(player.state.playing, isFalse);
      await player.dispose();
    },
  );

  // Fetch errors must not stop working audio or persist an unsuccessful choice.
  test(
    'a failed quality request leaves the original source and preference intact',
    () async {
      final repository = QualityRepository();
      final engine = QualityEngine();
      final saved = <AudioQuality>[];
      final player = PlaybackCoordinator(
        repository,
        engine,
        saveQuality: (q) async {
          saved.add(q);
        },
      );
      await player.playSongs(qualitySongs);
      await player.seek(const Duration(seconds: 25));
      repository.respond = (_, _) =>
          Future.error(const MusicFailure('restricted', code: -460));
      await player.changeQuality(AudioQuality.jymaster);
      expect(engine.loaded.length, 1);
      expect(player.state.playing, isTrue);
      expect(player.state.position.inSeconds, 25);
      expect(player.state.error, isNull);
      expect(player.state.qualityError, isNotNull);
      expect(player.state.preferredQuality, AudioQuality.exhigh);
      expect(saved, isEmpty);
      await player.dispose();
    },
  );

  // A late high-quality URL must not overwrite a more recent choice or song.
  test(
    'out of order quality lookups and song changes discard old results',
    () async {
      final repository = QualityRepository();
      final engine = QualityEngine();
      final player = PlaybackCoordinator(repository, engine);
      await player.playSongs(qualitySongs);
      final slow = Completer<StreamSource>();
      repository.respond = (id, q) => q == AudioQuality.lossless
          ? slow.future
          : Future.value(qualitySource(q, song: id));
      final old = player.changeQuality(AudioQuality.lossless);
      await player.changeQuality(AudioQuality.standard);
      await player.next();
      slow.complete(qualitySource(AudioQuality.lossless));
      await old;
      expect(player.state.song?.id, '2');
      expect(player.state.quality, 'standard');
      expect(engine.loaded.map((e) => e.path), [
        '/1-exhigh.mp3',
        '/1-standard.mp3',
        '/2-standard.mp3',
      ]);
      expect(player.state.pendingQuality, isNull);
      await player.dispose();
    },
  );

  // A source that cannot decode must restore the previous audio and its seek position.
  test('decoder failures roll back to the previous source', () async {
    final repository = QualityRepository();
    final engine = QualityEngine();
    final player = PlaybackCoordinator(repository, engine);
    await player.playSongs(qualitySongs);
    await player.seek(const Duration(seconds: 37));
    engine.beforeLoad = (uri) async {
      if (uri.path.contains('hires')) throw StateError('unsupported codec');
    };
    await player.changeQuality(AudioQuality.hires);
    expect(engine.uri?.path, '/1-exhigh.mp3');
    expect(engine.position.inSeconds, 37);
    expect(player.state.quality, 'exhigh');
    expect(player.state.playing, isTrue);
    expect(player.state.qualityError, isNotNull);
    expect(player.state.error, isNull);
    await player.dispose();
  });

  // Superseding a source load followed by a failed lookup must not leave silent, stale audio.
  test(
    'a superseded in-flight load rolls back when the latest request fails',
    () async {
      final repository = QualityRepository();
      final engine = QualityEngine();
      final player = PlaybackCoordinator(repository, engine);
      await player.playSongs(qualitySongs);
      await player.seek(const Duration(seconds: 18));
      final started = Completer<void>();
      final release = Completer<void>();
      engine.beforeLoad = (uri) async {
        if (uri.path.contains('lossless')) {
          started.complete();
          await release.future;
        }
      };
      final first = player.changeQuality(AudioQuality.lossless);
      await started.future;
      repository.respond = (_, _) =>
          Future.error(const MusicFailure('unavailable'));
      await player.changeQuality(AudioQuality.jymaster);
      release.complete();
      await first;
      expect(engine.uri?.path, '/1-exhigh.mp3');
      expect(player.state.quality, 'exhigh');
      expect(player.state.preferredQuality, AudioQuality.exhigh);
      expect(engine.position.inSeconds, 18);
      expect(player.state.playing, isTrue);
      expect(player.state.pendingQuality, isNull);
      await player.dispose();
    },
  );

  // Progress changes during loading must seek the replacement, not the discarded source.
  test('seeking during a source load applies to the replacement', () async {
    final repository = QualityRepository();
    final engine = QualityEngine();
    final player = PlaybackCoordinator(repository, engine);
    await player.playSongs(qualitySongs);
    final started = Completer<void>();
    final release = Completer<void>();
    engine.beforeLoad = (_) async {
      started.complete();
      await release.future;
    };
    final pending = player.changeQuality(AudioQuality.standard);
    await started.future;
    await player.seek(const Duration(seconds: 80));
    await player.pause();
    release.complete();
    await pending;
    expect(engine.position.inSeconds, 80);
    expect(player.state.position.inSeconds, 80);
    expect(player.state.playing, isFalse);
    await player.dispose();
  });

  // A queued song should use a compatible source once when the optional quality request fails.
  test('advanced failures on a new song fall back once and keep requested preference', () async {
    final repository = QualityRepository()
      ..respond = (id, q) => q == AudioQuality.lossless
          ? Future.error(const MusicFailure('restricted', code: -460))
          : Future.value(qualitySource(q, song: id));
    final player = PlaybackCoordinator(
      repository,
      QualityEngine(),
      initialQuality: AudioQuality.lossless,
    );
    await player.playSongs(qualitySongs);
    expect(repository.requests, [
      ('1', AudioQuality.lossless),
      ('1', AudioQuality.exhigh),
    ]);
    expect(player.state.playing, isTrue);
    expect(player.state.quality, 'exhigh');
    expect(player.state.preferredQuality, AudioQuality.lossless);
    expect(player.state.qualityError, isNotNull);
    await player.dispose();
  });

  // Stopping for logout invalidates any pending quality response and preference write.
  test('stop discards a pending quality lookup', () async {
    final repository = QualityRepository();
    final engine = QualityEngine();
    final player = PlaybackCoordinator(repository, engine);
    await player.playSongs(qualitySongs);
    final response = Completer<StreamSource>();
    repository.respond = (_, _) => response.future;
    final pending = player.changeQuality(AudioQuality.hires);
    await player.stop();
    response.complete(qualitySource(AudioQuality.hires));
    await pending;
    expect(player.state.queue, isEmpty);
    expect(engine.uri, isNull);
    expect(engine.loaded.length, 1);
    expect(player.state.preferredQuality, AudioQuality.exhigh);
    await player.dispose();
  });
}
