import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/models/radio.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';
import 'package:mygo_music_mobile/core/storage/playback_persistence.dart';
import 'package:mygo_music_mobile/core/storage/playback_store.dart';

import 'quality_test_support.dart';
import 'playback_restore_test_support.dart';

Song track(int id) => Song(id: '$id', name: 'Song $id', artist: 'Artist');
List<Song> tracks(int start, int count) => [
  for (var i = start; i < start + count; i++) track(i),
];

void main() {
  // Radio playback must preserve the ordinary queue, duplicate identities, shuffle history and disk checkpoint for a paused exit.
  test(
    'radio exit and cold restoration keep the suspended ordinary queue',
    () async {
      final store = MemoryPlaybackStore();
      final engine = QualityEngine();
      final player = PlaybackCoordinator(
        QualityRepository(),
        engine,
        persistence: PlaybackPersistence(store, 'test'),
      );
      await player.playSongs([
        qualitySongs[0],
        qualitySongs[0],
        qualitySongs[1],
      ], index: 1);
      player.setRepeat(RepeatMode.shuffle);
      await player.seek(const Duration(seconds: 43));
      final before = player.state;
      await player.startRadio(
        RadioMode.recommended,
        () async =>
            RadioStart(songs: tracks(10, 3), feed: (_) async => tracks(13, 3)),
      );
      await player.seek(const Duration(seconds: 15));
      await player.checkpoint();
      final disk = PlaybackRecord.decode(store.value!).snapshot;
      expect(
        disk.queue.map((e) => e.entryId),
        before.queue.map((e) => e.entryId),
      );
      expect(disk.position, const Duration(seconds: 43));
      await player.exitRadio();
      expect(player.state.queue, same(before.queue));
      expect(player.state.index, before.index);
      expect(player.state.shuffle, same(before.shuffle));
      expect(player.state.repeat, RepeatMode.shuffle);
      expect(player.state.position, const Duration(seconds: 43));
      expect(player.state.playing, isFalse);
      expect(engine.playing, isFalse);
      await player.play();
      expect(engine.position, const Duration(seconds: 43));
      final reopened = PlaybackCoordinator(
        QualityRepository(),
        QualityEngine(),
        persistence: PlaybackPersistence(store, 'test'),
      );
      await reopened.restore();
      expect(reopened.state.song!.id, '1');
      expect(reopened.state.radio.active, isFalse);
      expect(reopened.state.playing, isFalse);
      await reopened.dispose();
      await player.dispose();
    },
  );

  // Only one refill may run at a time; duplicated completion events cannot skip an extra song or restart paused audio.
  test(
    'radio refills once, deduplicates and respects pause while waiting',
    () async {
      final engine = QualityEngine();
      final player = PlaybackCoordinator(QualityRepository(), engine);
      final response = Completer<List<Song>>();
      var calls = 0;
      await player.startRadio(
        RadioMode.explore,
        () async => RadioStart(
          songs: tracks(10, 1),
          feed: (_) {
            calls++;
            return response.future;
          },
        ),
      );
      engine.publish(completed: true);
      engine.publish(completed: true);
      await settleQuality();
      expect(calls, 1);
      await player.pause();
      response.complete([
        track(10),
        track(11),
        track(11),
        track(12),
        track(13),
      ]);
      await settleQuality();
      expect(player.state.song!.id, '11');
      expect(player.state.queue.map((e) => e.song.id), [
        '10',
        '11',
        '12',
        '13',
      ]);
      expect(engine.playing, isFalse);
      expect(player.state.playing, isFalse);
      await player.dispose();
    },
  );

  // Changing FM type, selecting ordinary music, exiting or changing accounts must discard all late radio results.
  test('late starts and refills cannot outlive their source', () async {
    final player = PlaybackCoordinator(QualityRepository(), QualityEngine());
    await player.playSongs(qualitySongs);
    final old = Completer<RadioStart>();
    final starting = player.startRadio(RadioMode.recommended, () => old.future);
    await player.startRadio(
      RadioMode.familiar,
      () async =>
          RadioStart(songs: tracks(20, 3), feed: (_) async => tracks(23, 3)),
    );
    old.complete(RadioStart(songs: tracks(10, 3), feed: (_) async => []));
    await starting;
    expect(player.state.radio.mode, RadioMode.familiar);
    expect(player.state.song!.id, '20');
    final pending = Completer<List<Song>>();
    await player.startRadio(
      RadioMode.explore,
      () async => RadioStart(songs: tracks(30, 1), feed: (_) => pending.future),
    );
    await player.exitRadio();
    pending.complete(tracks(40, 3));
    await settleQuality();
    expect(player.state.song!.id, '1');
    expect(player.state.radio.active, isFalse);
    final login = Completer<RadioStart>();
    final waiting = player.startRadio(RadioMode.heart, () => login.future);
    await player.changeScope('another');
    login.complete(RadioStart(songs: tracks(50, 3), feed: (_) async => []));
    await waiting;
    expect(player.state.queue, isEmpty);
    expect(player.state.radio.pending, isNull);
    final replaced = Completer<RadioStart>();
    final request = player.startRadio(
      RadioMode.recommended,
      () => replaced.future,
    );
    await player.playSongs(qualitySongs);
    replaced.complete(RadioStart(songs: tracks(60, 3), feed: (_) async => []));
    await request;
    expect(player.state.song!.id, '1');
    final superseded = Completer<RadioStart>();
    final pendingNext = player.startRadio(
      RadioMode.recommended,
      () => superseded.future,
    );
    await player.next();
    superseded.complete(
      RadioStart(songs: tracks(70, 3), feed: (_) async => []),
    );
    await pendingNext;
    expect(player.state.song!.id, '2');
    expect(player.state.radio.active, isFalse);
    await player.dispose();
  });

  // Empty recommendations stop at the boundary and require an explicit retry rather than replaying or requesting forever.
  test(
    'empty feed stops without a retry loop and can recover explicitly',
    () async {
      final engine = QualityEngine();
      final player = PlaybackCoordinator(QualityRepository(), engine);
      var calls = 0;
      await player.startRadio(
        RadioMode.recommended,
        () async => RadioStart(
          songs: tracks(10, 1),
          feed: (_) async {
            calls++;
            return calls == 1 ? [] : tracks(11, 3);
          },
        ),
      );
      await settleQuality();
      expect(calls, 1);
      expect(player.state.radio.error, isNotNull);
      engine.publish(completed: true);
      await settleQuality();
      expect(player.state.song!.id, '10');
      expect(player.state.playing, isFalse);
      expect(calls, 1);
      await player.next();
      expect(player.state.song!.id, '11');
      expect(calls, 2);
      await player.dispose();
    },
  );

  // Failed trash writes leave the song intact; successful writes remove it and block it from subsequent feeds.
  test('trash is transactional and never changes a newer selection', () async {
    final player = PlaybackCoordinator(QualityRepository(), QualityEngine());
    final write = Completer<void>();
    var failed = true;
    await player.startRadio(
      RadioMode.recommended,
      () async => RadioStart(
        songs: tracks(10, 3),
        feed: (_) async => [track(10), ...tracks(13, 3)],
        trash: (_) =>
            failed ? Future.error(const MusicFailure('failed')) : write.future,
      ),
    );
    await player.trashRadioSong();
    expect(player.state.song!.id, '10');
    expect(player.state.queue, hasLength(3));
    failed = false;
    final trashing = player.trashRadioSong();
    await player.next();
    write.complete();
    await trashing;
    expect(player.state.song!.id, '11');
    expect(player.state.queue.any((e) => e.song.id == '10'), isFalse);
    await player.dispose();
  });

  // Entering heart mode from the current seed must preserve audio/position, and its feed must continue from the last queued song.
  test(
    'heart attaches to the current song without reloading its audio',
    () async {
      final engine = QualityEngine();
      final player = PlaybackCoordinator(QualityRepository(), engine);
      await player.playSongs(qualitySongs);
      await player.seek(const Duration(seconds: 36));
      final loads = engine.loaded.length;
      final lastIds = <String>[];
      await player.startRadio(
        RadioMode.heart,
        () async => RadioStart(
          songs: [qualitySongs[0], track(10), track(11)],
          continueSongId: '1',
          feed: (last) async {
            lastIds.add(last);
            return tracks(12, 3);
          },
        ),
      );
      expect(engine.loaded.length, loads);
      expect(engine.position, const Duration(seconds: 36));
      await player.next();
      await settleQuality();
      expect(lastIds, ['11']);
      await player.exitRadio();
      expect(player.state.position, const Duration(seconds: 36));
      await player.dispose();
    },
  );

  // A pause made while the first recommendations are loading must win over the pending start's original play intent.
  test(
    'pause during initial radio loading wins over late recommendations',
    () async {
      final engine = QualityEngine();
      final player = PlaybackCoordinator(QualityRepository(), engine);
      final initial = Completer<RadioStart>();
      final request = player.startRadio(
        RadioMode.familiar,
        () => initial.future,
      );
      await player.pause();
      initial.complete(RadioStart(songs: tracks(10, 3), feed: (_) async => []));
      await request;
      expect(player.state.song!.id, '10');
      expect(engine.playing, isFalse);
      expect(player.state.playing, isFalse);
      await player.dispose();
    },
  );

  // Cancelling a first pending FM request must leave ordinary shuffle history and current audio untouched.
  test('cancelling a pending radio keeps ordinary shuffle history', () async {
    final engine = QualityEngine();
    final player = PlaybackCoordinator(QualityRepository(), engine);
    await player.playSongs(qualitySongs);
    player.setRepeat(RepeatMode.shuffle);
    await player.seek(const Duration(seconds: 25));
    final before = player.state;
    final response = Completer<RadioStart>();
    final request = player.startRadio(RadioMode.explore, () => response.future);
    await player.exitRadio();
    expect(player.state.shuffle, same(before.shuffle));
    expect(player.state.queue, same(before.queue));
    expect(engine.position, const Duration(seconds: 25));
    expect(engine.playing, isTrue);
    response.complete(RadioStart(songs: tracks(10, 3), feed: (_) async => []));
    await request;
    expect(player.state.song!.id, '1');
    await player.dispose();
  });

  // Closing the app during radio must checkpoint the suspended ordinary queue instead of overwriting it with FM songs.
  test('disposal during radio saves the suspended queue', () async {
    final store = MemoryPlaybackStore();
    final player = PlaybackCoordinator(
      QualityRepository(),
      QualityEngine(),
      persistence: PlaybackPersistence(store, 'test'),
    );
    await player.playSongs(qualitySongs);
    await player.seek(const Duration(seconds: 42));
    await player.startRadio(
      RadioMode.explore,
      () async => RadioStart(songs: tracks(10, 3), feed: (_) async => []),
    );
    await player.dispose();
    final record = PlaybackRecord.decode(store.value!).snapshot;
    expect(record.song!.id, '1');
    expect(record.position, const Duration(seconds: 42));
  });

  // Trashing the last song with no new recommendations must silence it, retain the suspended queue, and allow an explicit retry.
  test(
    'trashing an exhausted radio never leaves rejected audio playing',
    () async {
      final engine = QualityEngine();
      final player = PlaybackCoordinator(QualityRepository(), engine);
      await player.playSongs(qualitySongs);
      var recover = false;
      await player.startRadio(
        RadioMode.recommended,
        () async => RadioStart(
          songs: tracks(10, 1),
          feed: (_) async => recover ? tracks(11, 3) : [],
          trash: (_) async {},
        ),
      );
      await settleQuality();
      await player.trashRadioSong();
      expect(player.state.song, isNull);
      expect(engine.playing, isFalse);
      expect(player.state.radio.active, isTrue);
      recover = true;
      await player.play();
      expect(player.state.song!.id, '11');
      await player.exitRadio();
      expect(player.state.song!.id, '1');
      expect(player.state.playing, isFalse);
      await player.dispose();
    },
  );
}
