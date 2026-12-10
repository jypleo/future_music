import 'dart:async';
import 'dart:io';

import 'package:mygo_music_mobile/core/models/audio_quality.dart';
import 'package:mygo_music_mobile/core/playback/playback_coordinator.dart';
import 'package:mygo_music_mobile/core/storage/playback_persistence.dart';
import 'package:mygo_music_mobile/core/storage/playback_store.dart';

import 'quality_test_support.dart';

class MemoryPlaybackStore implements PlaybackStore {
  String? value;
  final writes = <String>[];
  bool failWrite = false;
  bool failRead = false;
  bool failClear = false;
  Completer<void>? writeStarted;
  Completer<void>? releaseWrite;
  Completer<String?>? pendingRead;
  @override
  Future<String?> read() async {
    if (failRead) throw const FileSystemException('read unavailable');
    return pendingRead == null ? value : await pendingRead!.future;
  }

  @override
  Future<void> write(String next) async {
    if (failWrite) throw const FileSystemException('disk full');
    if (writeStarted?.isCompleted == false) writeStarted!.complete();
    await releaseWrite?.future;
    value = next;
    writes.add(next);
  }

  @override
  Future<void> clear() async {
    if (failClear) throw const FileSystemException('delete unavailable');
    value = null;
  }
}

final recordTime = DateTime.utc(2026, 11, 9);
String savedPlayback({
  String scope = 'guest',
  Duration position = const Duration(seconds: 53),
}) => PlaybackRecord(
  scope,
  PlaybackSnapshot(
    queue: [
      QueueEntry(10, qualitySongs[0]),
      QueueEntry(14, qualitySongs[0]),
      QueueEntry(19, qualitySongs[1]),
    ],
    index: 1,
    position: position,
    duration: QualityEngine.duration,
    repeat: RepeatMode.one,
  ),
  recordTime,
).encode();

PlaybackCoordinator restoringPlayer(
  MemoryPlaybackStore store, {
  String scope = 'guest',
  QualityEngine? engine,
  QualityRepository? repository,
}) => PlaybackCoordinator(
  repository ?? QualityRepository(),
  engine ?? QualityEngine(),
  initialQuality: AudioQuality.lossless,
  persistence: PlaybackPersistence(store, scope, now: () => recordTime),
);
