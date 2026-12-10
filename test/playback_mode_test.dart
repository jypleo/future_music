import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/playback/audio_adapter.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';
import 'package:mygo_music_mobile/core/playback/shuffle_state.dart';
import 'package:mygo_music_mobile/core/storage/playback_persistence.dart';
import 'package:mygo_music_mobile/core/storage/playback_store.dart';

import 'quality_test_support.dart';
import 'playback_restore_test_support.dart';

final modeSongs = [
  ...qualitySongs,
  const Song(id: '3', name: 'Third', artist: 'Artist'),
  const Song(id: '4', name: 'Fourth', artist: 'Artist'),
  qualitySongs[0],
];

Future<void> completeSong(
  PlaybackCoordinator player,
  QualityEngine engine,
) async {
  engine.position = engine.loadedDuration;
  engine.publish(completed: true);
  await settleQuality();
  await player.persistence?.flush();
}

void main() {
  // Some live sources underreport duration; reaching that value must not restart unfinished audio, while a genuinely completed snapshot must replay from zero.
  test('completion uses the engine event and survives restart independently of reported duration', () async {
    final store = MemoryPlaybackStore();
    final engine = QualityEngine();
    final player = PlaybackCoordinator(
      QualityRepository(),
      engine,
      persistence: PlaybackPersistence(store, 'guest'),
    );
    player.setRepeat(RepeatMode.sequence);
    await player.playSongs([qualitySongs.first]);
    engine.position = QualityEngine.duration + const Duration(seconds: 30);
    engine.publish();
    await player.pause();
    final loads = engine.loaded.length;
    await player.play();
    expect(engine.loaded.length, loads);
    expect(
      engine.position,
      QualityEngine.duration + const Duration(seconds: 30),
    );
    expect(player.state.completed, isFalse);
    await completeSong(player, engine);
    await player.checkpoint();
    final reopenedEngine = QualityEngine();
    final reopened = restoringPlayer(store, engine: reopenedEngine);
    await reopened.restore();
    expect(reopened.state.completed, isTrue);
    expect(reopened.state.playing, isFalse);
    await reopened.play();
    expect(reopened.state.position, Duration.zero);
    expect(reopenedEngine.position, Duration.zero);
    expect(reopened.state.playing, isTrue);
    await player.dispose();
    await reopened.dispose();
  });

  // Natural completion and rapid random next commands must advance one traversal step each while only the newest URL may load.
  test('shuffle completion and rapid next preserve traversal but discard stale audio', () async {
    final repository = QualityRepository();
    final engine = QualityEngine();
    final player = PlaybackCoordinator(repository, engine, random: Random(2));
    await player.playSongs(modeSongs);
    player.setRepeat(RepeatMode.shuffle);
    engine.position = QualityEngine.duration;
    engine.publish(completed: true);
    engine.publish(completed: true);
    await settleQuality();
    expect(player.state.shuffle!.cursor, 1);
    expect(engine.loaded.length, 2);
    final slow = Completer<StreamSource>();
    var requests = 0;
    repository.respond = (id, quality) => ++requests == 1
        ? slow.future
        : Future.value(qualitySource(quality, song: id));
    final earlier = player.next();
    final latest = player.next();
    await latest;
    final current = player.state.index;
    slow.complete(qualitySource(player.state.preferredQuality));
    await earlier;
    expect(player.state.index, current);
    expect(player.state.shuffle!.cursor, 3);
    expect(engine.loaded.length, 3);
    expect(player.state.playing, isTrue);
    await player.dispose();
  });

  // Long-running shuffle must keep bounded history without breaking the most recent back/forward path.
  test('shuffle history stays bounded across many rounds', () {
    final random = Random(5);
    var state = ShuffleState.start([10, 20], 10, random);
    for (var i = 0; i < ShuffleState.maxHistory + 10; i++) {
      state = state.next([10, 20], random);
    }
    expect(state.history.length, ShuffleState.maxHistory);
    expect(state.cursor, ShuffleState.maxHistory - 1);
    final current = state.current;
    expect(state.previous().next([10, 20], random).current, current);
  });

  // Sequence playback previously wrapped unconditionally; completion must retain the last entry and replay it only on a new play intent.
  test(
    'sequence ends without wrapping and play restarts the completed song',
    () async {
      final engine = QualityEngine();
      final repository = QualityRepository();
      final player = PlaybackCoordinator(repository, engine);
      player.setRepeat(RepeatMode.sequence);
      await player.playSongs(qualitySongs);
      await completeSong(player, engine);
      expect(player.state.index, 1);
      expect(player.state.playing, isTrue);
      final loads = engine.loaded.length;
      await completeSong(player, engine);
      engine.publish(completed: true);
      await settleQuality();
      expect(player.state.index, 1);
      expect(player.state.queue.length, 2);
      expect(player.state.completed, isTrue);
      expect(player.state.position, QualityEngine.duration);
      expect(player.state.playing, isFalse);
      expect(engine.loaded.length, loads);
      await player.play();
      expect(player.state.index, 1);
      expect(player.state.position, Duration.zero);
      expect(player.state.completed, isFalse);
      expect(player.state.playing, isTrue);
      await player.dispose();
    },
  );

  // Manual next at the sequence tail must stop even if a source request is still pending, and previous at its head must not wrap.
  test('sequence manual boundaries cancel a pending selection without clearing the queue', () async {
    final repository = QualityRepository();
    final engine = QualityEngine();
    final player = PlaybackCoordinator(repository, engine);
    player.setRepeat(RepeatMode.sequence);
    await player.playSongs(qualitySongs);
    await player.previous();
    expect(player.state.index, 0);
    final response = Completer<StreamSource>();
    repository.respond = (_, _) => response.future;
    final selecting = player.select(1);
    await player.next();
    response.complete(qualitySource(player.state.preferredQuality, song: '2'));
    await selecting;
    expect(player.state.index, 1);
    expect(player.state.playing, isFalse);
    expect(player.state.loading, isFalse);
    expect(engine.loaded.length, 1);
    expect(player.state.queue.length, 2);
    await player.dispose();
  });

  // Single repeat must repeat only natural completion, while queue repeat must wrap forward and backward.
  test(
    'repeat-one and repeat-queue distinguish completion from manual navigation',
    () async {
      final engine = QualityEngine();
      final player = PlaybackCoordinator(QualityRepository(), engine);
      await player.playSongs(qualitySongs);
      player.setRepeat(RepeatMode.one);
      await completeSong(player, engine);
      expect(player.state.index, 0);
      expect(player.state.position, Duration.zero);
      await player.next();
      expect(player.state.index, 1);
      player.setRepeat(RepeatMode.queue);
      await completeSong(player, engine);
      expect(player.state.index, 0);
      await player.previous();
      expect(player.state.index, 1);
      await player.dispose();
    },
  );

  // A shuffle round must visit every queue identity once, including duplicate songs, without immediately repeating at a round boundary.
  test(
    'shuffle uses all queue entries once per round across deterministic seeds',
    () async {
      for (var seed = 0; seed < 10; seed++) {
        final player = PlaybackCoordinator(
          QualityRepository(),
          QualityEngine(),
          random: Random(seed),
        );
        player.setRepeat(RepeatMode.shuffle);
        await player.playSongs(modeSongs);
        final expected = player.state.queue.map((e) => e.entryId).toSet();
        final first = <int>{player.state.queue[player.state.index].entryId};
        for (var i = 1; i < modeSongs.length; i++) {
          await player.next();
          expect(
            first.add(player.state.queue[player.state.index].entryId),
            isTrue,
          );
        }
        expect(first, expected);
        final last = player.state.queue[player.state.index].entryId;
        final second = <int>{};
        for (var i = 0; i < modeSongs.length; i++) {
          await player.next();
          final current = player.state.queue[player.state.index].entryId;
          if (i == 0) expect(current, isNot(last));
          expect(second.add(current), isTrue);
        }
        expect(second, expected);
        await player.dispose();
      }
    },
  );

  // Back/forward in shuffle must replay real history across round boundaries instead of consuming or redrawing the remaining bag.
  test('shuffle previous and next follow history and long progress first seeks to zero', () async {
    final engine = QualityEngine();
    final player = PlaybackCoordinator(
      QualityRepository(),
      engine,
      random: Random(4),
    );
    await player.playSongs(modeSongs);
    player.setRepeat(RepeatMode.shuffle);
    final visits = [player.state.index];
    for (var i = 0; i < 6; i++) {
      await player.next();
      visits.add(player.state.index);
    }
    final remaining = player.state.shuffle!.remaining.toList();
    await player.seek(const Duration(seconds: 12));
    await player.previous();
    expect(player.state.index, visits.last);
    expect(player.state.position, Duration.zero);
    for (var i = 5; i >= 0; i--) {
      await player.previous();
      expect(player.state.index, visits[i]);
      expect(player.state.shuffle!.remaining, remaining);
    }
    await player.previous();
    expect(player.state.index, visits.first);
    for (var i = 1; i <= 6; i++) {
      await player.next();
      expect(player.state.index, visits[i]);
      expect(player.state.shuffle!.remaining, remaining);
    }
    await player.dispose();
  });

  // Mode changes must not load audio, change its progress or override pause; direct queue selection starts a fresh shuffle round.
  test('mode switching preserves audio intent and selection resets only the shuffle traversal', () async {
    final engine = QualityEngine();
    final player = PlaybackCoordinator(
      QualityRepository(),
      engine,
      random: Random(9),
    );
    await player.playSongs(modeSongs);
    await player.seek(const Duration(seconds: 31));
    await player.pause();
    final loads = engine.loaded.length;
    for (final mode in RepeatMode.values) {
      player.setRepeat(mode);
      expect(engine.loaded.length, loads);
      expect(player.state.position.inSeconds, 31);
      expect(player.state.playing, isFalse);
    }
    player.setRepeat(RepeatMode.shuffle);
    final shuffle = player.state.shuffle;
    player.setRepeat(RepeatMode.shuffle);
    expect(identical(shuffle, player.state.shuffle), isTrue);
    await player.next();
    await player.select(3);
    expect(player.state.shuffle!.history, [player.state.queue[3].entryId]);
    expect(player.state.shuffle!.remaining.length, modeSongs.length - 1);
    await player.playSongs(qualitySongs);
    expect(player.state.shuffle!.history, [player.state.queue.first.entryId]);
    expect(player.state.shuffle!.remaining, [player.state.queue.last.entryId]);
    await player.dispose();
  });

  // Empty and single-entry queues must be safe in all modes; sequence alone stops naturally after its only song.
  test(
    'empty and single-song queues obey every mode without navigation errors',
    () async {
      for (final mode in RepeatMode.values) {
        final engine = QualityEngine();
        final player = PlaybackCoordinator(QualityRepository(), engine);
        player.setRepeat(mode);
        await player.next();
        await player.previous();
        await player.play();
        expect(engine.loaded, isEmpty);
        await player.playSongs([qualitySongs.first]);
        await completeSong(player, engine);
        expect(player.state.index, 0);
        expect(player.state.playing, mode != RepeatMode.sequence);
        await player.stop();
        expect(player.state.shuffle, isNull);
        await player.dispose();
      }
    },
  );

  // Schema upgrades must preserve old paused snapshots and restore shuffle's forward path, not merely its selected mode.
  test(
    'v1 migration and v2 shuffle restoration preserve playable history',
    () async {
      final store = MemoryPlaybackStore();
      final legacy = jsonDecode(savedPlayback()) as Map<String, dynamic>;
      legacy['schemaVersion'] = 1;
      legacy.remove('shuffle');
      store.value = jsonEncode(legacy);
      final migrated = restoringPlayer(store);
      await migrated.restore();
      expect(migrated.state.position.inSeconds, 53);
      expect(migrated.state.repeat, RepeatMode.one);
      await migrated.checkpoint();
      expect(jsonDecode(store.value!)['schemaVersion'], 2);
      await migrated.dispose();
      final original = PlaybackCoordinator(
        QualityRepository(),
        QualityEngine(),
        random: Random(7),
        persistence: PlaybackPersistence(store, 'guest'),
      );
      await original.playSongs(modeSongs);
      original.setRepeat(RepeatMode.shuffle);
      await original.next();
      await original.next();
      final expectedNext = original.state.index;
      await original.previous();
      await original.pause();
      final reopenedEngine = QualityEngine();
      final reopened = restoringPlayer(store, engine: reopenedEngine);
      await reopened.restore();
      expect(reopened.state.repeat, RepeatMode.shuffle);
      expect(reopened.state.shuffle!.history, original.state.shuffle!.history);
      expect(
        reopened.state.shuffle!.remaining,
        original.state.shuffle!.remaining,
      );
      expect(reopened.state.shuffle!.cursor, original.state.shuffle!.cursor);
      expect(reopenedEngine.loaded, isEmpty);
      await reopened.next();
      expect(reopened.state.index, expectedNext);
      await original.dispose();
      await reopened.dispose();
    },
  );

  // Corrupt traversal identities or a mismatched cursor must be rejected instead of selecting another song after restart.
  test(
    'shuffle snapshots validate history, cursor and remaining queue identities',
    () async {
      final store = MemoryPlaybackStore();
      final player = restoringPlayer(store);
      await player.playSongs(modeSongs);
      player.setRepeat(RepeatMode.shuffle);
      await player.next();
      await player.checkpoint();
      final raw = jsonDecode(store.value!) as Map<String, dynamic>;
      final data = raw['shuffle'] as Map<String, dynamic>;
      for (final invalid in [
        {...data, 'history': []},
        {
          ...data,
          'history': [999],
        },
        {...data, 'cursor': 999},
        {
          ...data,
          'remaining': [999],
        },
        {
          ...data,
          'remaining': [player.state.queue[player.state.index].entryId],
        },
        {
          ...data,
          'remaining': [
            player.state.queue.first.entryId,
            player.state.queue.first.entryId,
          ],
        },
      ]) {
        expect(
          () => PlaybackRecord.decode(jsonEncode({...raw, 'shuffle': invalid})),
          throwsFormatException,
        );
      }
      await player.dispose();
    },
  );

  // Media-session commands and state must use the coordinator's same modes, including completed state and shuffle history.
  test(
    'system repeat and shuffle commands share the player state and navigation',
    () async {
      final engine = QualityEngine();
      final player = PlaybackCoordinator(
        QualityRepository(),
        engine,
        random: Random(1),
      );
      await player.playSongs(qualitySongs);
      final handler = MusicAudioHandler(player);
      await handler.setShuffleMode(AudioServiceShuffleMode.all);
      await settleQuality();
      expect(player.state.repeat, RepeatMode.shuffle);
      expect(
        handler.playbackState.value.shuffleMode,
        AudioServiceShuffleMode.all,
      );
      await handler.skipToNext();
      await handler.skipToPrevious();
      expect(player.state.index, 0);
      await handler.setRepeatMode(AudioServiceRepeatMode.one);
      await settleQuality();
      expect(player.state.repeat, RepeatMode.one);
      expect(
        handler.playbackState.value.repeatMode,
        AudioServiceRepeatMode.one,
      );
      expect(
        handler.playbackState.value.shuffleMode,
        AudioServiceShuffleMode.none,
      );
      await handler.setRepeatMode(AudioServiceRepeatMode.none);
      await player.select(1);
      await completeSong(player, engine);
      await settleQuality();
      expect(player.state.completed, isTrue);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.completed,
      );
      await handler.dispose();
      await player.dispose();
    },
  );
}
