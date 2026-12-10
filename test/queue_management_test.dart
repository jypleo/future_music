import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/core/models/audio_quality.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/playback/audio_adapter.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';

import 'playback_restore_test_support.dart';
import 'quality_test_support.dart';

const queueSongs = [
  ...qualitySongs,
  Song(id: '3', name: 'Song three', artist: 'Artist'),
  Song(id: '4', name: 'Song four', artist: 'Artist'),
];

int currentId(PlaybackCoordinator player) =>
    player.state.queue[player.state.index].entryId;
List<int> entryIds(PlaybackCoordinator player) =>
    player.state.queue.map((e) => e.entryId).toList();

void main() {
  // Adding to an empty queue creates a paused selection without resolving audio, including in shuffle mode.
  test('empty insertion stays silent until explicit play', () async {
    for (final mode in RepeatMode.values) {
      final repository = QualityRepository();
      final engine = QualityEngine();
      final player = PlaybackCoordinator(repository, engine);
      player.setRepeat(mode);
      await player.addNext(queueSongs.first);
      await player.appendSongs([queueSongs.first]);
      expect(player.state.queue.map((e) => e.song.id), ['1', '1']);
      expect(entryIds(player).toSet().length, 2);
      expect(player.state.playing, isFalse);
      expect(repository.requests, isEmpty);
      expect(engine.loaded, isEmpty);
      await player.play();
      expect(engine.playing, isTrue);
      await player.dispose();
    }
  });

  // Queue edits must preserve the active entry and progress even when identical songs have distinct identities.
  test('insert append reorder and noncurrent removal preserve audio', () async {
    final engine = QualityEngine();
    final player = PlaybackCoordinator(QualityRepository(), engine);
    await player.playSongs(queueSongs, index: 1);
    final original = entryIds(player);
    final active = currentId(player);
    await player.seek(const Duration(seconds: 42));
    await player.addNext(queueSongs[1]);
    final duplicate = player.state.queue[2].entryId;
    expect(duplicate, isNot(active));
    await player.appendSongs([queueSongs[0]]);
    final appended = player.state.queue.last.entryId;
    await player.moveEntry(active, 4);
    expect(entryIds(player), [
      original[0],
      duplicate,
      original[2],
      original[3],
      active,
      appended,
    ]);
    await player.moveNext(duplicate);
    expect(entryIds(player), [
      original[0],
      original[2],
      original[3],
      active,
      duplicate,
      appended,
    ]);
    await player.removeEntry(original[0]);
    await player.removeEntry(duplicate);
    expect(currentId(player), active);
    expect(player.state.position.inSeconds, 42);
    expect(player.state.playing, isTrue);
    expect(engine.loaded.length, 1);
    await player.pause();
    await player.moveEntry(active, 0);
    expect(player.state.position.inSeconds, 42);
    expect(player.state.playing, isFalse);
    expect(engine.loaded.length, 1);
    await player.dispose();
  });

  // Removing the playing entry selects its successor or the remaining tail, and removing the last entry stops the engine.
  test(
    'removing current follows successor then tail while preserving play intent',
    () async {
      final engine = QualityEngine();
      final player = PlaybackCoordinator(QualityRepository(), engine);
      await player.playSongs(queueSongs, index: 2);
      final original = entryIds(player);
      await player.removeEntry(original[2]);
      expect(currentId(player), original[3]);
      expect(player.state.playing, isTrue);
      expect(player.state.position, Duration.zero);
      await player.removeEntry(original[3]);
      expect(currentId(player), original[1]);
      expect(player.state.playing, isTrue);
      await player.removeEntry(original[0]);
      await player.removeEntry(original[1]);
      expect(player.state.queue, isEmpty);
      expect(player.state.index, -1);
      expect(engine.playing, isFalse);
      expect(engine.uri, isNull);
      await player.dispose();
    },
  );

  // Removing a paused restored current entry must reset the successor's progress without fetching or starting audio.
  test(
    'paused removal remains lazy and resumes the selected replacement',
    () async {
      final store = MemoryPlaybackStore()..value = savedPlayback();
      final repository = QualityRepository();
      final engine = QualityEngine();
      final player = restoringPlayer(
        store,
        engine: engine,
        repository: repository,
      );
      await player.restore();
      await player.removeEntry(14);
      expect(currentId(player), 19);
      expect(player.state.position, Duration.zero);
      expect(player.state.playing, isFalse);
      expect(repository.requests, isEmpty);
      expect(engine.loaded, isEmpty);
      await player.play();
      expect(repository.requests.single.$1, '2');
      expect(engine.playing, isTrue);
      await player.pause();
      await player.seek(const Duration(seconds: 18));
      await player.removeEntry(19);
      expect(currentId(player), 10);
      expect(player.state.position, Duration.zero);
      expect(engine.loaded.length, 1);
      await player.play();
      expect(repository.requests.last.$1, '1');
      await player.dispose();
    },
  );

  // Regression: removing a resolving current song must invalidate its late URL rather than replacing the successor's audio.
  test('deletion cancels late selection and late quality responses', () async {
    final repository = QualityRepository();
    final engine = QualityEngine();
    final player = PlaybackCoordinator(repository, engine);
    await player.playSongs(queueSongs);
    final original = entryIds(player);
    final response = Completer<StreamSource>();
    repository.respond = (id, quality) => id == '2'
        ? response.future
        : Future.value(qualitySource(quality, song: id));
    final pending = player.selectEntry(original[1]);
    await player.removeEntry(original[1]);
    response.complete(qualitySource(AudioQuality.exhigh, song: '2'));
    await pending;
    expect(currentId(player), original[2]);
    expect(engine.uri!.path, contains('/3-'));
    expect(engine.loaded.length, 2);
    final qualityResponse = Completer<StreamSource>();
    repository.respond = (id, quality) => quality == AudioQuality.lossless
        ? qualityResponse.future
        : Future.value(qualitySource(quality, song: id));
    final changing = player.changeQuality(AudioQuality.lossless);
    await player.removeEntry(original[2]);
    qualityResponse.complete(qualitySource(AudioQuality.lossless, song: '3'));
    await changing;
    expect(currentId(player), original[3]);
    expect(engine.uri!.path, contains('/4-'));
    expect(player.state.pendingQuality, isNull);
    expect(engine.loaded.length, 3);
    await player.dispose();
  });

  // Reordering during URL resolution must keep the requested identity; clearing during resolution must prevent late playback.
  test(
    'reorder preserves pending identity and clear cancels resolution',
    () async {
      final repository = QualityRepository();
      final engine = QualityEngine();
      final player = PlaybackCoordinator(repository, engine);
      await player.playSongs(queueSongs);
      final original = entryIds(player);
      final response = Completer<StreamSource>();
      repository.respond = (_, _) => response.future;
      final selecting = player.selectEntry(original[1]);
      await player.moveEntry(original[1], 3);
      response.complete(qualitySource(AudioQuality.exhigh, song: '2'));
      await selecting;
      expect(currentId(player), original[1]);
      expect(player.state.index, 3);
      expect(engine.uri!.path, contains('/2-'));
      final late = Completer<StreamSource>();
      repository.respond = (_, _) => late.future;
      final selection = player.selectEntry(original[0]);
      await player.stop();
      late.complete(qualitySource(AudioQuality.exhigh));
      await selection;
      expect(player.state.queue, isEmpty);
      expect(engine.uri, isNull);
      expect(engine.playing, isFalse);
      await player.dispose();
    },
  );

  // Explicit next in shuffle must override forward history without duplicating queue entries or leaving deleted identities in traversal.
  test(
    'shuffle next priority and deletion keep valid restorable traversal',
    () async {
      final store = MemoryPlaybackStore();
      final player = restoringPlayer(store);
      await player.playSongs(queueSongs);
      player.setRepeat(RepeatMode.shuffle);
      await player.next();
      await player.next();
      await player.previous();
      final active = currentId(player);
      final chosen = entryIds(player).firstWhere((id) => id != active);
      final length = player.state.queue.length;
      await player.moveNext(chosen);
      expect(player.state.queue.length, length);
      expect(currentId(player), active);
      await player.next();
      expect(currentId(player), chosen);
      await player.addNext(queueSongs.first);
      final added = player.state.queue[player.state.index + 1].entryId;
      await player.next();
      expect(currentId(player), added);
      await player.removeEntry(chosen);
      await player.removeEntry(added);
      final valid = entryIds(player).toSet();
      expect(player.state.shuffle!.history.every(valid.contains), isTrue);
      expect(player.state.shuffle!.remaining.every(valid.contains), isTrue);
      await player.checkpoint();
      final restored = restoringPlayer(store);
      await restored.restore();
      expect(restored.state.error, isNull);
      expect(currentId(restored), currentId(player));
      expect(restored.state.shuffle!.history, player.state.shuffle!.history);
      for (var i = 0; i < 12; i++) {
        await restored.next();
        expect(valid.contains(currentId(restored)), isTrue);
      }
      await player.dispose();
      await restored.dispose();
    },
  );

  // Editing and restarting must retain exact identities/order/progress, allocate fresh IDs, and clear the persisted queue when emptied.
  test(
    'edited duplicate queue survives restart and clear removes snapshot',
    () async {
      final store = MemoryPlaybackStore();
      final player = restoringPlayer(store);
      await player.playSongs(queueSongs, index: 1);
      final active = currentId(player);
      await player.addNext(queueSongs[1]);
      await player.appendSongs([queueSongs[0]]);
      await player.moveEntry(active, 3);
      await player.removeEntry(player.state.queue.first.entryId);
      await player.seek(const Duration(seconds: 27));
      await player.pause();
      final ids = entryIds(player);
      final next = ids.reduce(max) + 1;
      final restored = restoringPlayer(store);
      await restored.restore();
      expect(entryIds(restored), ids);
      expect(currentId(restored), active);
      expect(restored.state.position.inSeconds, 27);
      expect(restored.state.playing, isFalse);
      await restored.addNext(queueSongs.first);
      expect(restored.state.queue[restored.state.index + 1].entryId, next);
      for (final entry in restored.state.queue.toList()) {
        await restored.removeEntry(entry.entryId);
      }
      expect(store.value, isNull);
      final empty = restoringPlayer(store);
      await empty.restore();
      expect(empty.state.queue, isEmpty);
      await player.dispose();
      await restored.dispose();
      await empty.dispose();
    },
  );

  // Regression: system queue publication used to miss reorders when length and first entry were unchanged.
  test(
    'system media queue follows internal reorder remove and clear',
    () async {
      final player = PlaybackCoordinator(QualityRepository(), QualityEngine());
      await player.playSongs(queueSongs);
      final handler = MusicAudioHandler(player);
      final ids = entryIds(player);
      await player.moveEntry(ids[1], 3);
      await settleQuality();
      expect(
        handler.queue.value.map((e) => e.id),
        entryIds(player).map((id) => '$id'),
      );
      await handler.skipToQueueItem(3);
      expect(currentId(player), ids[1]);
      await player.removeEntry(ids[2]);
      await settleQuality();
      expect(handler.playbackState.value.queueIndex, player.state.index);
      expect(handler.mediaItem.value!.id, '${ids[1]}');
      await player.stop();
      await settleQuality();
      expect(handler.queue.value, isEmpty);
      expect(handler.mediaItem.value, isNull);
      await handler.dispose();
      await player.dispose();
    },
  );

  // A full queue rejects additions atomically, while stale entry IDs and invalid moves remain safe no-ops.
  test('queue limit and stale actions never corrupt a selection', () async {
    final player = PlaybackCoordinator(QualityRepository(), QualityEngine());
    await player.appendSongs(
      List.filled(PlaybackCoordinator.maxQueueEntries, queueSongs.first),
    );
    final queue = player.state.queue;
    await expectLater(
      player.addNext(queueSongs.last),
      throwsA(isA<MusicFailure>()),
    );
    await expectLater(
      player.appendSongs([queueSongs.last]),
      throwsA(isA<MusicFailure>()),
    );
    await expectLater(
      player.playSongs([
        ...List.filled(PlaybackCoordinator.maxQueueEntries, queueSongs.first),
        queueSongs.last,
      ]),
      throwsA(isA<MusicFailure>()),
    );
    await player.selectEntry(-1);
    await player.moveEntry(-1, 0);
    await player.moveEntry(queue.first.entryId, queue.length);
    await player.moveNext(-1);
    await player.moveNext(queue.first.entryId);
    await player.removeEntry(-1);
    expect(identical(queue, player.state.queue), isTrue);
    expect(currentId(player), queue.first.entryId);
    await player.dispose();
  });
}
