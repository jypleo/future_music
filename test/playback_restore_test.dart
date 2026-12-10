import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/core/models/audio_quality.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';
import 'package:mygo_music_mobile/core/storage/playback_persistence.dart';
import 'package:mygo_music_mobile/core/storage/playback_store.dart';

import 'quality_test_support.dart';

import 'playback_restore_test_support.dart';

void main() {
  // Reopening must preserve duplicate queue identities and progress without fetching or emitting any audio.
  test(
    'restore is paused and manual play resolves a fresh source then seeks',
    () async {
      final store = MemoryPlaybackStore()..value = savedPlayback();
      final engine = QualityEngine();
      final repository = QualityRepository();
      final player = restoringPlayer(
        store,
        engine: engine,
        repository: repository,
      );
      await player.restore();
      expect(player.state.queue.map((e) => e.entryId), [10, 14, 19]);
      expect(player.state.queue.map((e) => e.song.id), ['1', '1', '2']);
      expect(player.state.index, 1);
      expect(player.state.position.inSeconds, 53);
      expect(player.state.repeat, RepeatMode.one);
      expect(player.state.playing, isFalse);
      expect(repository.requests, isEmpty);
      expect(engine.loaded, isEmpty);
      expect(engine.playCalls, 0);
      await player.play();
      expect(repository.requests, [('1', AudioQuality.lossless)]);
      expect(engine.position.inSeconds, 53);
      expect(player.state.playing, isTrue);
      await player.playSongs(qualitySongs);
      expect(player.state.queue.first.entryId, greaterThan(19));
      await player.dispose();
    },
  );

  // A network failure when resuming must retain the checkpoint so a later retry resumes rather than restarting the song.
  test(
    'failed resume keeps its position and pause during retry wins',
    () async {
      final store = MemoryPlaybackStore()..value = savedPlayback();
      final engine = QualityEngine();
      final repository = QualityRepository()
        ..respond = (_, _) => Future.error(const MusicFailure('offline'));
      final player = restoringPlayer(
        store,
        engine: engine,
        repository: repository,
      );
      await player.restore();
      await player.play();
      expect(player.state.error, isNotNull);
      expect(player.state.position.inSeconds, 53);
      final response = Completer<StreamSource>();
      repository.respond = (_, _) => response.future;
      final retry = player.play();
      await player.seek(const Duration(seconds: 71));
      await player.pause();
      response.complete(qualitySource(AudioQuality.lossless));
      await retry;
      expect(engine.position.inSeconds, 71);
      expect(engine.playCalls, 0);
      expect(player.state.playing, isFalse);
      expect(player.state.error, isNull);
      await player.dispose();
    },
  );

  // A duration change on the freshly acquired source must bound the restored seek and allow a new selection to supersede it.
  test(
    'resume clamps to the real duration and late resume loses to a new song',
    () async {
      final store = MemoryPlaybackStore()..value = savedPlayback();
      final engine = QualityEngine()
        ..loadedDuration = const Duration(seconds: 40);
      final repository = QualityRepository();
      final player = restoringPlayer(
        store,
        engine: engine,
        repository: repository,
      );
      await player.restore();
      await player.play();
      expect(engine.position.inSeconds, 40);
      await player.dispose();
      store.value = savedPlayback();
      final nextEngine = QualityEngine();
      final response = Completer<StreamSource>();
      repository.respond = (id, q) => id == '1'
          ? response.future
          : Future.value(qualitySource(q, song: id));
      final next = restoringPlayer(
        store,
        engine: nextEngine,
        repository: repository,
      );
      await next.restore();
      final pending = next.play();
      await next.select(2);
      response.complete(qualitySource(AudioQuality.lossless));
      await pending;
      expect(next.state.song?.id, '2');
      expect(nextEngine.loaded.length, 1);
      expect(nextEngine.position, Duration.zero);
      await next.dispose();
    },
  );

  // A restart after progress, seek, pause and mode changes must read the latest checkpoint without relying on disposal.
  test(
    'periodic progress and explicit actions save before the app exits',
    () async {
      final store = MemoryPlaybackStore();
      final engine = QualityEngine();
      final player = restoringPlayer(store, engine: engine);
      await player.playSongs(qualitySongs);
      await player.persistence!.flush();
      final before = store.writes.length;
      for (var second = 1; second <= 9; second++) {
        engine.position = Duration(seconds: second);
        engine.publish();
      }
      await player.persistence!.flush();
      expect(store.writes.length, before);
      engine.position = const Duration(seconds: 10);
      engine.publish();
      await player.persistence!.flush();
      expect(
        PlaybackRecord.decode(store.value!).snapshot.position.inSeconds,
        10,
      );
      await player.seek(const Duration(seconds: 13));
      expect(
        PlaybackRecord.decode(store.value!).snapshot.position.inSeconds,
        13,
      );
      engine.position = const Duration(seconds: 14);
      engine.publish();
      await player.pause();
      player.cycleRepeat();
      await player.persistence!.flush();
      final reopenedEngine = QualityEngine();
      final reopened = restoringPlayer(store, engine: reopenedEngine);
      await reopened.restore();
      expect(reopened.state.position.inSeconds, 14);
      expect(reopened.state.repeat, RepeatMode.one);
      expect(reopened.state.playing, isFalse);
      expect(reopenedEngine.loaded, isEmpty);
      await player.dispose();
      await reopened.dispose();
    },
  );

  // Clearing a queue and logging out must win over already running writes and unresolved stream requests.
  test(
    'scope barrier deletes an in-flight old checkpoint and rejects late audio',
    () async {
      final store = MemoryPlaybackStore()
        ..writeStarted = Completer<void>()
        ..releaseWrite = Completer<void>();
      final engine = QualityEngine();
      final repository = QualityRepository();
      final player = restoringPlayer(
        store,
        scope: 'account-a',
        engine: engine,
        repository: repository,
      );
      await player.playSongs(qualitySongs);
      await store.writeStarted!.future;
      final response = Completer<StreamSource>();
      repository.respond = (_, _) => response.future;
      final pending = player.next();
      final switching = player.changeScope('guest');
      store.releaseWrite!.complete();
      await switching;
      response.complete(qualitySource(AudioQuality.lossless, song: '2'));
      await pending;
      expect(store.value, isNull);
      expect(player.state.queue, isEmpty);
      expect(engine.uri, isNull);
      await player.dispose();
      store.value = savedPlayback(scope: 'account-a');
      final other = restoringPlayer(store, scope: 'account-b');
      await other.restore();
      expect(other.state.queue, isEmpty);
      expect(store.value, isNull);
      await other.playSongs(qualitySongs);
      await other.stop();
      expect(store.value, isNull);
      await other.dispose();
    },
  );

  // A disk read started at launch must not overwrite music the user selected while it was pending.
  test('late restoration cannot replace a newer queue', () async {
    final store = MemoryPlaybackStore()..pendingRead = Completer<String?>();
    final player = restoringPlayer(store);
    final restoring = player.restore();
    await settleQuality();
    await player.playSongs([qualitySongs[1]]);
    store.pendingRead!.complete(savedPlayback());
    await restoring;
    expect(player.state.song?.id, '2');
    expect(player.state.queue.length, 1);
    expect(player.state.playing, isTrue);
    await player.dispose();
  });

  // Storage failures must be visible but cannot turn a playable song into an audio error or poison subsequent saves.
  test(
    'read and write failures leave playback usable and later saves recover',
    () async {
      final store = MemoryPlaybackStore()
        ..value = savedPlayback()
        ..failRead = true;
      final player = restoringPlayer(store);
      await player.restore();
      expect(player.state.persistenceError, isNotNull);
      await player.checkpoint();
      expect(store.value, savedPlayback());
      store.failRead = false;
      store.failWrite = true;
      await player.playSongs(qualitySongs);
      await player.checkpoint();
      expect(player.state.playing, isTrue);
      expect(player.state.error, isNull);
      expect(player.state.persistenceError, isNotNull);
      store.failWrite = false;
      await player.seek(const Duration(seconds: 17));
      expect(player.state.persistenceError, isNull);
      expect(
        PlaybackRecord.decode(store.value!).snapshot.position.inSeconds,
        17,
      );
      await player.dispose();
    },
  );

  // Interrupted atomic replacement must leave the prior complete snapshot readable, while malformed data safely resets.
  test(
    'atomic files ignore incomplete writes and malformed records recover',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'mygo-playback-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/private/snapshot.json');
      final store = FilePlaybackStore(file);
      await store.write(savedPlayback());
      await File('${file.path}.pending').writeAsString('{');
      expect(
        PlaybackRecord.decode((await store.read())!)
            .snapshot
            .position
            .inSeconds,
        53,
      );
      await store.write(savedPlayback(position: const Duration(seconds: 21)));
      expect(
        PlaybackRecord.decode((await store.read())!)
            .snapshot
            .position
            .inSeconds,
        21,
      );
      final mutations = <String>[
        '{',
        jsonEncode({
          ...jsonDecode(savedPlayback()) as Map,
          'schemaVersion': 999,
        }),
        jsonEncode({
          ...jsonDecode(savedPlayback()) as Map,
          'currentEntryId': 999,
        }),
        jsonEncode({...jsonDecode(savedPlayback()) as Map, 'positionMs': -1}),
        jsonEncode({
          ...jsonDecode(savedPlayback()) as Map,
          'entries': [
            (jsonDecode(savedPlayback())['entries'] as List).first,
            (jsonDecode(savedPlayback())['entries'] as List).first,
          ],
        }),
      ];
      for (final value in mutations) {
        await file.writeAsString(value);
        final player = PlaybackCoordinator(
          QualityRepository(),
          QualityEngine(),
          persistence: PlaybackPersistence(store, 'guest'),
        );
        await player.restore();
        expect(player.state.queue, isEmpty);
        expect(player.state.persistenceError, isNotNull);
        expect(await store.read(), isNull);
        await player.playSongs(qualitySongs);
        await player.checkpoint();
        expect(player.state.playing, isTrue);
        await player.dispose();
      }
    },
  );

  // Checkpoints must exclude transient URLs, credentials, loading/errors and a playing flag, even after live playback.
  test(
    'stored records contain only restorable state and clamp invalid progress',
    () async {
      final store = MemoryPlaybackStore();
      final player = restoringPlayer(store);
      await player.playSongs(qualitySongs);
      await player.seek(const Duration(seconds: 77));
      final raw = store.value!;
      expect(raw, isNot(contains('audio.example')));
      expect(raw, isNot(contains('playing')));
      expect(raw, isNot(contains('Cookie')));
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      decoded['positionMs'] = 999999;
      final snapshot = PlaybackRecord.decode(jsonEncode(decoded)).snapshot;
      expect(snapshot.position, QualityEngine.duration);
      expect(snapshot.playing, isFalse);
      await player.dispose();
    },
  );
}
