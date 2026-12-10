import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/models/music_platform.dart';
import '../core/playback/playback_coordinator.dart';
import '../core/storage/playback_persistence.dart';
import '../core/storage/recent_history.dart';
import '../core/storage/quality_preferences.dart';

class PlatformPlayback {
  const PlatformPlayback({this.persistence, this.history, this.quality});
  final PlaybackPersistence? persistence;
  final RecentHistory? history;
  final QualityPreferences? quality;
}

/// A serialized switch stops the shared engine before exposing the next adapter.
class PlatformController {
  PlatformController({
    required this.repositories,
    required this.player,
    required this.current,
    required this.playback,
    this.preferences,
  }) {
    player.repositoryForSong = (song) => platformForId(song.id) == current
        ? player.repository
        : repositories[platformForId(song.id)]!;
    player.historyForSong = (song) => platformForId(song.id) == current
        ? player.recentHistory
        : playback[platformForId(song.id)]?.history;
    for (final entry in repositories.entries) {
      entry.value.onPlaybackScopeChanged = (scope) {
        final stores = playback[entry.key];
        if (entry.key == current) {
          _scopeTail = player.changeScope(scope);
        } else {
          _scopeTail = Future.wait([
            if (player.state.queue.any(
              (queued) => platformForId(queued.song.id) == entry.key,
            ))
              player.stop(),
            if (stores?.persistence != null)
              stores!.persistence!.changeScope(scope),
            if (stores?.history != null) stores!.history!.changeScope(scope),
          ]).then((_) {});
        }
        unawaited(_scopeTail.catchError((Object _) {}));
      };
    }
  }
  final Map<MusicPlatform, PlatformRepository> repositories;
  final PlaybackCoordinator player;
  final Map<MusicPlatform, PlatformPlayback> playback;
  final SharedPreferences? preferences;
  MusicPlatform current;
  bool switching = false;
  Future<void> _scopeTail = Future.value();
  final _changes = StreamController<MusicPlatform>.broadcast(sync: true);
  final _busyChanges = StreamController<bool>.broadcast(sync: true);
  Stream<MusicPlatform> get changes => _changes.stream;
  Stream<bool> get busyChanges => _busyChanges.stream;
  PlatformRepository get repository => repositories[current]!;
  Future<void> select(MusicPlatform next) async {
    if (switching || next == current) return;
    switching = true;
    _busyChanges.add(true);
    try {
      repository.cancelLogin();
      await _scopeTail;
      final stores = playback[next];
      await player.switchRepository(
        repositories[next]!,
        nextPersistence: stores?.persistence,
        nextHistory: stores?.history,
        nextQuality: stores?.quality?.quality,
        nextSaveQuality: stores?.quality?.save,
      );
      current = next;
      _changes.add(next);
      // Store failures never roll the running player back to a different adapter.
      final saved = await preferences?.setString('music.platform', next.name);
      if (saved == false) throw StateError('无法保存音乐平台选择');
    } finally {
      switching = false;
      _busyChanges.add(false);
    }
  }

  Future<void> dispose() async {
    for (final repo in repositories.values) {
      repo.cancelLogin();
      repo.onPlaybackScopeChanged = null;
    }
    await _changes.close();
    await _busyChanges.close();
  }
}

final platformControllerProvider = Provider<PlatformController?>((ref) => null);
final platformBusyProvider = StreamProvider<bool>((ref) async* {
  final controller = ref.watch(platformControllerProvider);
  yield controller?.switching ?? false;
  if (controller != null) yield* controller.busyChanges;
});
final musicPlatformProvider = StreamProvider<MusicPlatform>((ref) async* {
  final controller = ref.watch(platformControllerProvider);
  yield controller?.current ?? MusicPlatform.netease;
  if (controller != null) yield* controller.changes;
});
final currentPlatformProvider = Provider<MusicPlatform>(
  (ref) =>
      ref.watch(musicPlatformProvider).value ??
      ref.watch(platformControllerProvider)?.current ??
      MusicPlatform.netease,
);
