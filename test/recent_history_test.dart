import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';
import 'package:mygo_music_mobile/core/storage/recent_history.dart';

import 'playback_restore_test_support.dart';
import 'quality_test_support.dart';

class MemoryRecentStore extends MemoryPlaybackStore
    implements RecentHistoryStore {
  Completer<void>? clearStarted;
  Completer<void>? releaseClear;
  @override
  Future<void> clear() async {
    if (clearStarted?.isCompleted == false) clearStarted!.complete();
    await releaseClear?.future;
    await super.clear();
  }
}

class RecentHarness {
  RecentHarness({MemoryRecentStore? store})
    : store = store ?? MemoryRecentStore() {
    history = RecentHistory(
      this.store,
      'guest',
      now: () => recordTime.add(tick),
      elapsed: () => tick,
    );
    player = PlaybackCoordinator(
      QualityRepository(),
      engine,
      recentHistory: history,
    );
  }
  final MemoryRecentStore store;
  Duration tick = Duration.zero;
  final engine = QualityEngine();
  late final RecentHistory history;
  late final PlaybackCoordinator player;
  void advance(int seconds, {bool buffering = false}) {
    tick += Duration(seconds: seconds);
    engine.position += Duration(seconds: seconds);
    engine.controller.add(
      EngineEvent(
        playing: engine.playing,
        buffering: buffering,
        position: engine.position,
        duration: QualityEngine.duration,
      ),
    );
  }

  Future<void> dispose() async {
    await player.dispose();
    await history.dispose();
  }
}

void main() {
  // Regression: a corrupt-record cleanup that finished after a scope change could erase the new account's in-memory history with its old notice.
  test(
    'late corrupt recovery cannot overwrite a newer account or listen',
    () async {
      final store = MemoryRecentStore()
        ..value = '{broken'
        ..clearStarted = Completer<void>()
        ..releaseClear = Completer<void>();
      final h = RecentHarness(store: store);
      final restoring = h.history.restore();
      await store.clearStarted!.future;
      final changing = h.player.changeScope('new');
      await h.player.playSongs([qualitySongs.last]);
      h.advance(5);
      store.releaseClear!.complete();
      await Future.wait([restoring, changing]);
      await h.history.flush();
      expect(h.history.state.entries.single.song.id, '2');
      expect(h.history.state.error, isNull);
      expect(jsonDecode(store.value!)['accountScope'], 'new');
      await h.dispose();
    },
  );

  // Only five seconds of audible elapsed time qualify; seeks, buffering, restoration and long paused intervals must not manufacture a listen.
  test(
    'history measures listening rather than seek position or paused time',
    () async {
      final h = RecentHarness();
      await h.player.appendSongs(qualitySongs);
      h.advance(30);
      expect(h.history.state.entries, isEmpty);
      await h.player.play();
      await h.player.seek(const Duration(seconds: 200));
      h.advance(2, buffering: true);
      h.advance(20, buffering: false);
      expect(h.history.state.entries, isEmpty);
      h.advance(1);
      await h.player.pause();
      h.advance(50);
      expect(h.history.state.entries, isEmpty);
      await h.player.play();
      h.advance(1);
      expect(h.history.state.entries, isEmpty);
      h.advance(1);
      expect(h.history.state.entries.single.song.id, '1');
      expect(h.history.state.entries.single.playedAt, recordTime.add(h.tick));
      await h.history.flush();
      final raw = jsonDecode(h.store.value!) as Map<String, dynamic>;
      expect(raw['entries'], hasLength(1));
      expect(h.store.value, isNot(contains('audio.example')));
      final writes = h.store.writes.length;
      h.advance(20);
      await h.history.flush();
      expect(h.store.writes.length, writes);
      await h.dispose();
    },
  );

  // Fast skips are excluded, replaying the same entry starts a new visit, and repeated songs merge at the front after qualifying again.
  test(
    'fast skips and repeat-one keep a unique most-recent song list',
    () async {
      final h = RecentHarness();
      await h.player.playSongs(qualitySongs);
      h.advance(4);
      await h.player.next();
      h.advance(5);
      expect(h.history.state.entries.map((e) => e.song.id), ['2']);
      await h.player.select(0);
      h.advance(5);
      expect(h.history.state.entries.map((e) => e.song.id), ['1', '2']);
      final playedAt = h.history.state.entries.first.playedAt;
      h.player.setRepeat(RepeatMode.one);
      h.engine.publish(completed: true);
      await settleQuality();
      h.advance(5);
      expect(h.history.state.entries.length, 2);
      expect(h.history.state.entries.first.playedAt.isAfter(playedAt), isTrue);
      await h.dispose();
    },
  );

  // History must survive restart without starting audio, and clearing it must leave current playback and the queue untouched.
  test(
    'offline restore and clear are independent of the active queue',
    () async {
      final h = RecentHarness();
      await h.player.playSongs(qualitySongs);
      h.advance(5);
      await h.history.flush();
      final restored = RecentHistory(h.store, 'guest');
      await restored.restore();
      expect(restored.state.entries.single.song.id, '1');
      expect(
        restored.state.entries.single.playedAt,
        h.history.state.entries.single.playedAt,
      );
      await h.history.clear();
      expect(h.store.value, isNull);
      expect(h.player.state.playing, isTrue);
      expect(h.player.state.queue.length, 2);
      h.advance(20);
      expect(h.history.state.entries, isEmpty);
      await h.player.next();
      h.advance(5);
      expect(h.history.state.entries.single.song.id, '2');
      await restored.dispose();
      await h.dispose();
    },
  );

  // Session barriers must erase old personal history even if an old write is already in progress and new history is queued behind it.
  test('scope changes fence in-flight writes and reject another account on restore', () async {
    final store = MemoryRecentStore()
      ..writeStarted = Completer<void>()
      ..releaseWrite = Completer<void>();
    final h = RecentHarness(store: store);
    await h.player.playSongs(qualitySongs);
    h.advance(5);
    await store.writeStarted!.future;
    final changing = h.player.changeScope('new-session');
    expect(h.history.state.entries, isEmpty);
    store.releaseWrite!.complete();
    await changing;
    expect(store.value, isNull);
    expect(h.player.state.queue, isEmpty);
    await h.player.playSongs([qualitySongs[1]]);
    h.advance(5);
    await h.history.flush();
    expect(jsonDecode(store.value!)['accountScope'], 'new-session');
    expect(h.history.state.entries.single.song.id, '2');
    final other = RecentHistory(store, 'guest');
    await other.restore();
    expect(other.state.entries, isEmpty);
    expect(store.value, isNull);
    await other.dispose();
    await h.dispose();
  });

  // Disk failures must preserve the working in-memory list and audio; damaged metadata must reset safely while read failures preserve the original file.
  test('history handles corrupt records and disk failures without disrupting audio', () async {
    final store = MemoryRecentStore()..failWrite = true;
    final h = RecentHarness(store: store);
    await h.player.playSongs(qualitySongs);
    h.advance(5);
    await h.history.flush();
    expect(h.history.state.error, isNotNull);
    expect(h.history.state.entries.length, 1);
    expect(h.player.state.playing, isTrue);
    store.failWrite = false;
    await h.player.next();
    h.advance(5);
    await h.history.flush();
    expect(h.history.state.error, isNull);
    final original = store.value;
    store.failRead = true;
    final restored = RecentHistory(store, 'guest');
    await restored.restore();
    expect(restored.state.error, isNotNull);
    expect(store.value, original);
    store.failRead = false;
    store.value = '{broken';
    await restored.restore();
    expect(restored.state.entries, isEmpty);
    expect(restored.state.error, isNotNull);
    expect(store.value, isNull);
    await restored.dispose();
    await h.dispose();
  });

  // The recent list is bounded at 500 unique songs, retaining the newest metadata after repeated listens.
  test('history retains only the latest 500 distinct songs', () async {
    final store = MemoryRecentStore();
    var elapsed = Duration.zero;
    final history = RecentHistory(
      store,
      'guest',
      elapsed: () => elapsed,
      now: () => recordTime,
    );
    for (var i = 0; i <= RecentHistory.maxEntries; i++) {
      final entry = QueueEntry(
        i,
        Song(id: '$i', name: 'Song $i', artist: 'Artist'),
      );
      history.observe(
        PlaybackSnapshot(queue: [entry], index: 0, playing: true),
        generation: i,
      );
      elapsed += const Duration(seconds: 5);
      history.observe(
        PlaybackSnapshot(queue: [entry], index: 0, playing: true),
        generation: i,
      );
    }
    await history.flush();
    expect(history.state.entries.length, 500);
    expect(history.state.entries.first.song.id, '500');
    expect(history.state.entries.last.song.id, '1');
    final restored = RecentHistory(store, 'guest');
    await restored.restore();
    expect(restored.state.entries.length, 500);
    await history.dispose();
    await restored.dispose();
  });
}
