import 'dart:async';
import 'dart:math';

import '../models/music.dart';
import '../models/audio_quality.dart';
import '../models/radio.dart';
import 'playback_state.dart';
import 'shuffle_state.dart';
import '../storage/playback_persistence.dart';
import '../storage/recent_history.dart';

export 'playback_state.dart';

part 'radio_playback.dart';

class EngineEvent {
  const EngineEvent({
    this.playing = false,
    this.buffering = false,
    this.completed = false,
    this.position = Duration.zero,
    this.duration,
  });
  final bool playing;
  final bool buffering;
  final bool completed;
  final Duration position;
  final Duration? duration;
}

abstract interface class PlaybackEngine {
  Stream<EngineEvent> get events;
  Future<Duration?> load(Uri uri, {Map<String, String>? headers});
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> setVolume(double volume);
  Future<void> stop();
  Future<void> dispose();
}

/// The only owner of queue and engine commands, shared with system controls.
class PlaybackCoordinator {
  PlaybackCoordinator(
    this.repository,
    this.engine, {
    AudioQuality initialQuality = AudioQuality.exhigh,
    this.saveQuality,
    this.persistence,
    this.recentHistory,
    this.streamResolver,
    this.repositoryForSong,
    this.saveVolume,
    Random? random,
  }) : _random = random ?? Random() {
    _state = PlaybackSnapshot(preferredQuality: initialQuality);
    persistence?.onNotice = (message) {
      if (message == _state.persistenceError) return;
      _emit(
        error: _state.error,
        persistenceError: message,
        clearPersistenceError: message == null,
        savePlayback: false,
      );
    };
    _subscription = engine.events.listen(
      _onEngine,
      onError: (Object _) => _handleEngineFailure(),
    );
  }
  MusicRepository repository;
  MusicRepository Function(Song)? repositoryForSong;
  RecentHistory? Function(Song)? historyForSong;
  RecentHistory? _observedHistory;
  final PlaybackEngine engine;
  final Future<StreamSource> Function(
    MusicRepository,
    Song,
    AudioQuality, {
    Future<bool> Function(StreamSource)? load,
    bool Function()? isCurrent,
    Set<String> failedSourceIds,
  })?
  streamResolver;
  Future<void> Function(AudioQuality)? saveQuality;
  final Future<void> Function(double)? saveVolume;
  PlaybackPersistence? persistence;
  RecentHistory? recentHistory;
  final Random _random;
  final _changes = StreamController<PlaybackSnapshot>.broadcast(sync: true);
  late final StreamSubscription<EngineEvent> _subscription;
  PlaybackSnapshot _state = const PlaybackSnapshot();
  PlaybackSnapshot get state => _state;
  Stream<PlaybackSnapshot> get changes => _changes.stream;
  int _generation = 0;
  int _engineGeneration = -1;
  int _completedGeneration = -1;
  int _entryId = 0;
  int _qualityGeneration = 0;
  StreamSource? _activeSource;
  Set<String> _failedSourceIds = const {};
  int? _replacementGeneration;
  Duration? _replacementPosition;
  Duration? _resumePosition;
  bool _intentPlaying = false;
  bool _enginePaused = false;
  bool _radioStartPlaying = false;
  bool _disposed = false;
  Future<void> _engineTail = Future.value();
  Future<void> _preferenceTail = Future.value();
  Future<void> _volumeTail = Future.value();
  int _volumeRevision = 0;
  double _confirmedVolume = 1;
  double _unmutedVolume = 1;
  int _radioGeneration = 0;
  PlaybackSnapshot? _ordinaryQueue;
  RadioFeed? _radioFeed;
  Future<void> Function(String)? _radioTrash;
  Future<void>? _radioFetch;
  Future<void>? _radioNext;
  int? _refillAtEntry;
  final _radioSeen = <String>{};
  final _radioTrashed = <String>{};

  void _emit({
    List<QueueEntry>? queue,
    int? index,
    bool? playing,
    bool? loading,
    Duration? position,
    Duration? duration,
    String? error,
    String? quality,
    AudioQuality? preferredQuality,
    AudioQuality? requestedQuality,
    AudioQuality? pendingQuality,
    String? qualityError,
    bool clearPendingQuality = false,
    bool clearQualityError = false,
    RepeatMode? repeat,
    bool reset = false,
    String? persistenceError,
    bool clearPersistenceError = false,
    bool savePlayback = true,
    ShuffleState? shuffle,
    bool clearShuffle = false,
    bool? completed,
    RadioPlayback? radio,
    double? volume,
    String? volumeError,
    bool clearVolumeError = false,
  }) {
    if (_disposed) return;
    _state = PlaybackSnapshot(
      queue: queue ?? _state.queue,
      index: index ?? _state.index,
      playing: playing ?? _state.playing,
      mediaPlaying: _intentPlaying && !_enginePaused && error == null,
      loading: loading ?? _state.loading,
      position: position ?? _state.position,
      duration: reset ? duration : duration ?? _state.duration,
      error: error,
      quality: reset ? quality : quality ?? _state.quality,
      preferredQuality: preferredQuality ?? _state.preferredQuality,
      requestedQuality: requestedQuality ?? _state.requestedQuality,
      pendingQuality: clearPendingQuality
          ? null
          : pendingQuality ?? _state.pendingQuality,
      qualityError: clearQualityError
          ? null
          : qualityError ?? _state.qualityError,
      repeat: repeat ?? _state.repeat,
      persistenceError: clearPersistenceError
          ? null
          : persistenceError ?? _state.persistenceError,
      shuffle: clearShuffle ? null : shuffle ?? _state.shuffle,
      completed: completed ?? (reset ? false : _state.completed),
      radio: radio ?? _state.radio,
      volume: volume ?? _state.volume,
      volumeError: clearVolumeError ? null : volumeError ?? _state.volumeError,
    );
    _changes.add(_state);
    final history = _state.song == null
        ? recentHistory
        : historyForSong == null
        ? recentHistory
        : historyForSong!(_state.song!);
    if (_observedHistory != history) {
      _observedHistory?.observe(
        const PlaybackSnapshot(),
        generation: _generation,
      );
      unawaited(_observedHistory?.flush());
      _observedHistory = history;
    }
    history?.observe(_state, generation: _generation);
    if (savePlayback) persistence?.record(_ordinaryQueue ?? _state);
  }

  /// Startup restores metadata only; fresh credentials and audio are resolved on play.
  Future<void> restore() async {
    final generation = _generation;
    final saved = await persistence?.restore();
    if (saved == null ||
        _disposed ||
        generation != _generation ||
        _state.queue.isNotEmpty) {
      return;
    }
    _entryId = saved.queue.fold(
      0,
      (next, entry) => entry.entryId >= next ? entry.entryId + 1 : next,
    );
    _emit(
      queue: saved.queue,
      index: saved.index,
      position: saved.position,
      duration: saved.duration,
      repeat: saved.repeat,
      playing: false,
      loading: false,
      reset: true,
      savePlayback: false,
      shuffle: saved.shuffle,
      completed: saved.completed,
    );
  }

  Future<void> checkpoint() async {
    final saved = _ordinaryQueue ?? _state;
    if (saved.song != null) persistence?.record(saved, force: true);
    await persistence?.flush();
    await recentHistory?.flush();
    if (_observedHistory != recentHistory) await _observedHistory?.flush();
    await _volumeTail;
  }

  /// Volume belongs to the shared engine, independent of catalog and queue.
  Future<void> setVolume(double value) {
    if (_disposed || !value.isFinite) return Future.value();
    final target = value.clamp(0.0, 1.0);
    final revision = ++_volumeRevision;
    if (target > 0) _unmutedVolume = target;
    _emit(
      volume: target,
      error: _state.error,
      clearVolumeError: true,
      savePlayback: false,
    );
    final next = _volumeTail.then((_) async {
      if (_disposed || revision != _volumeRevision) return;
      try {
        await engine.setVolume(target);
        _confirmedVolume = target;
      } catch (_) {
        if (!_disposed && revision == _volumeRevision) {
          _emit(
            volume: _confirmedVolume,
            volumeError: '音量调整失败，请重试',
            error: _state.error,
            savePlayback: false,
          );
        }
        return;
      }
      if (_disposed || revision != _volumeRevision) return;
      try {
        await saveVolume?.call(target);
      } catch (_) {
        if (!_disposed && revision == _volumeRevision) {
          _emit(
            volumeError: '音量已调整，但未能保存，请重试',
            error: _state.error,
            savePlayback: false,
          );
        }
      }
    });
    _volumeTail = next;
    return next;
  }

  Future<void> toggleMute() =>
      setVolume(_state.volume == 0 ? _unmutedVolume : 0);

  /// Keep one audio engine while preserving each platform's paused queue on disk.
  Future<void> switchRepository(
    MusicRepository next, {
    PlaybackPersistence? nextPersistence,
    RecentHistory? nextHistory,
    AudioQuality? nextQuality,
    Future<void> Function(AudioQuality)? nextSaveQuality,
  }) async {
    final oldPersistence = persistence;
    final oldHistory = recentHistory;
    final saved = _ordinaryQueue ?? _state;
    persistence = null;
    recentHistory = null;
    oldPersistence?.onNotice = null;
    // stop invalidates song, quality and radio generations before any await.
    final stopped = stop();
    oldHistory?.observe(const PlaybackSnapshot(), generation: _generation);
    if (saved.song != null) oldPersistence?.record(saved, force: true);
    await stopped;
    await oldPersistence?.flush();
    await oldHistory?.flush();
    await _preferenceTail;
    repository = next;
    if (nextQuality != null) {
      saveQuality = nextSaveQuality;
      _emit(
        preferredQuality: nextQuality,
        clearPersistenceError: true,
        savePlayback: false,
      );
    }
    persistence = nextPersistence;
    recentHistory = nextHistory;
    nextPersistence?.onNotice = (message) {
      _emit(
        error: _state.error,
        persistenceError: message,
        clearPersistenceError: message == null,
        savePlayback: false,
      );
    };
    await nextHistory?.restore();
    await restore();
  }

  /// Invalidate pending disk work before changing credentials or exposing a new account.
  Future<void> changeScope(String scope) async {
    final historyCleared = recentHistory?.changeScope(scope);
    final cleared = persistence?.changeScope(scope);
    await stop();
    await cleared;
    await historyCleared;
  }

  Future<void> _serial(Future<void> Function() action) {
    final next = _engineTail.then((_) => action());
    _engineTail = next.catchError((Object _) {});
    return next;
  }

  Future<void> playSongs(List<Song> songs, {int index = 0}) async {
    if (songs.isEmpty || index < 0 || index >= songs.length || _disposed) {
      return;
    }
    _checkQueueSize(songs.length);
    _discardRadio();
    final queue = List<QueueEntry>.unmodifiable(
      songs.map((song) => QueueEntry(_entryId++, song)),
    );
    _emit(
      queue: queue,
      index: index,
      position: Duration.zero,
      duration: songs[index].duration,
      reset: true,
      playing: false,
      shuffle: _state.repeat == RepeatMode.shuffle
          ? ShuffleState.start(
              queue.map((e) => e.entryId).toList(),
              queue[index].entryId,
              _random,
            )
          : null,
      clearShuffle: _state.repeat != RepeatMode.shuffle,
    );
    await _select(index);
  }

  Future<void> select(int index) {
    if (index < 0 || index >= _state.queue.length || _disposed) {
      return Future.value();
    }
    _cancelPendingRadio();
    final shuffle = _state.repeat == RepeatMode.shuffle
        ? ShuffleState.start(_entryIds, _state.queue[index].entryId, _random)
        : null;
    return _select(index, shuffle: shuffle);
  }

  static const maxQueueEntries = 10000;
  void _checkQueueSize(int length) {
    if (length > maxQueueEntries) {
      throw const MusicFailure('播放队列最多容纳 10000 首歌曲，请先移除部分歌曲');
    }
  }

  Future<void> selectEntry(int entryId) =>
      select(_state.queue.indexWhere((e) => e.entryId == entryId));

  Future<void> appendSongs(List<Song> songs) => _addSongs(songs);
  Future<void> addNext(Song song) => _addSongs([song], next: true);

  Future<void> _addSongs(List<Song> songs, {bool next = false}) async {
    if (songs.isEmpty || _disposed) return;
    _checkQueueSize(_state.queue.length + songs.length);
    _discardRadio();
    final added = songs.map((song) => QueueEntry(_entryId++, song)).toList();
    if (_state.queue.isEmpty) {
      _intentPlaying = false;
      _emit(
        queue: List.unmodifiable(added),
        index: 0,
        playing: false,
        loading: false,
        position: Duration.zero,
        duration: added.first.song.duration,
        reset: true,
        shuffle: _state.repeat == RepeatMode.shuffle
            ? ShuffleState.start(
                added.map((e) => e.entryId).toList(),
                added.first.entryId,
                _random,
              )
            : null,
        clearShuffle: _state.repeat != RepeatMode.shuffle,
      );
    } else {
      final queue = _state.queue.toList()
        ..insertAll(next ? _state.index + 1 : _state.queue.length, added);
      var shuffle = _state.shuffle?.add(
        added.map((e) => e.entryId).toList(),
        _random,
      );
      if (next && shuffle != null) {
        shuffle = shuffle.prioritize(added.first.entryId);
      }
      _emit(
        queue: List.unmodifiable(queue),
        shuffle: shuffle,
        error: _state.error,
      );
    }
    await checkpoint();
  }

  Future<void> moveEntry(int entryId, int toIndex) async {
    final from = _state.queue.indexWhere((e) => e.entryId == entryId);
    if (_disposed ||
        from < 0 ||
        toIndex < 0 ||
        toIndex >= _state.queue.length ||
        from == toIndex) {
      return;
    }
    final current = _state.queue[_state.index].entryId;
    final queue = _state.queue.toList();
    queue.insert(toIndex, queue.removeAt(from));
    _emit(
      queue: List.unmodifiable(queue),
      index: queue.indexWhere((e) => e.entryId == current),
      error: _state.error,
    );
    await checkpoint();
  }

  Future<void> moveNext(int entryId) async {
    final from = _state.queue.indexWhere((e) => e.entryId == entryId);
    if (_disposed || from < 0 || from == _state.index) return;
    final current = _state.queue[_state.index].entryId;
    final queue = _state.queue.toList();
    final entry = queue.removeAt(from);
    final index = queue.indexWhere((e) => e.entryId == current);
    queue.insert(index + 1, entry);
    _emit(
      queue: List.unmodifiable(queue),
      index: index,
      shuffle: _state.shuffle?.prioritize(entryId),
      error: _state.error,
    );
    await checkpoint();
  }

  Future<void> removeEntry(int entryId) async {
    final removed = _state.queue.indexWhere((e) => e.entryId == entryId);
    if (_disposed || removed < 0) return;
    final wasCurrent = removed == _state.index;
    final intentPlaying = _intentPlaying;
    final current = _state.queue[_state.index].entryId;
    final queue = _state.queue.toList()..removeAt(removed);
    if (queue.isEmpty) {
      await stop();
      return;
    }
    if (!wasCurrent) {
      _emit(
        queue: List.unmodifiable(queue),
        index: queue.indexWhere((e) => e.entryId == current),
        shuffle: _state.shuffle?.remove(entryId),
        error: _state.error,
      );
      await checkpoint();
      return;
    }
    final index = removed.clamp(0, queue.length - 1);
    final shuffle = _state.shuffle?.remove(
      entryId,
      replacement: queue[index].entryId,
    );
    ++_generation;
    ++_qualityGeneration;
    _engineGeneration = -1;
    _activeSource = null;
    _resumePosition = null;
    _emit(
      queue: List.unmodifiable(queue),
      index: index,
      shuffle: shuffle,
      playing: false,
      loading: false,
      position: Duration.zero,
      duration: queue[index].song.duration,
      reset: true,
      clearPendingQuality: true,
      clearQualityError: true,
    );
    if (intentPlaying) {
      await _select(index, play: true);
    } else {
      try {
        await _serial(engine.pause);
      } catch (_) {
        _emit(error: '暂停失败，请重试');
      }
      await checkpoint();
    }
  }

  List<int> get _entryIds => _state.queue.map((e) => e.entryId).toList();

  /// Preserve the queue and position while invalidating URLs from a changed source.
  Future<void> pauseForSourceChange() async {
    _cancelPendingRadio();
    ++_generation;
    ++_qualityGeneration;
    _engineGeneration = -1;
    _activeSource = null;
    _resumePosition = _state.position;
    _intentPlaying = false;
    _emit(
      playing: false,
      loading: false,
      clearPendingQuality: true,
      clearQualityError: true,
    );
    await _serial(engine.stop);
    await checkpoint();
  }

  Future<StreamSource> _stream(
    Song song,
    AudioQuality quality, {
    Future<bool> Function(StreamSource)? load,
    bool Function()? isCurrent,
  }) async {
    final resolver = streamResolver;
    final official = repositoryForSong?.call(song) ?? repository;
    if (resolver != null) {
      return resolver(
        official,
        song,
        quality,
        load: load,
        isCurrent: isCurrent,
        failedSourceIds: _failedSourceIds,
      );
    }
    final source = await official.stream(song.id, quality: quality);
    if (isCurrent?.call() == false) throw const MusicFailure('播放已更改');
    if (load != null) await load(source);
    return source;
  }

  Future<void> _select(
    int index, {
    Duration position = Duration.zero,
    ShuffleState? shuffle,
    bool play = true,
    Set<String> failedSourceIds = const {},
  }) async {
    if (index < 0 || index >= _state.queue.length || _disposed) return;
    final generation = ++_generation;
    ++_qualityGeneration;
    _engineGeneration = -1;
    _activeSource = null;
    _failedSourceIds = Set.unmodifiable(failedSourceIds);
    _resumePosition = position;
    _intentPlaying = play;
    _enginePaused = false;
    final song = _state.queue[index].song;
    _emit(
      index: index,
      playing: false,
      loading: true,
      position: position,
      duration: position > Duration.zero
          ? _state.duration ?? song.duration
          : song.duration,
      reset: true,
      clearPendingQuality: true,
      clearQualityError: true,
      shuffle: shuffle,
    );
    // Silence the previous source while its replacement is resolved.
    unawaited(
      _serial(() async {
        await engine.pause();
      }).catchError((Object _) {}),
    );
    try {
      final requested = _state.preferredQuality;
      StreamSource? source;
      Duration? duration;
      Object? lastError;
      var actualRequest = requested;
      for (final quality in requested.playbackFallbacks) {
        try {
          final candidate = await _stream(
            song,
            quality,
            isCurrent: () => generation == _generation && !_disposed,
            load: (candidate) async {
              var loaded = false;
              await _serial(() async {
                if (generation != _generation || _disposed) return;
                duration = await engine.load(
                  candidate.uri,
                  headers: candidate.headers.isEmpty ? null : candidate.headers,
                );
                loaded = true;
              });
              return loaded;
            },
          );
          if (generation != _generation || _disposed) return;
          source = candidate;
          actualRequest = quality;
          break;
        } catch (error) {
          if (generation != _generation || _disposed) return;
          lastError = error;
        }
      }
      if (source == null) throw lastError!;
      if (generation != _generation || _disposed) return;
      final loadedSource = source;
      final qualityError = actualRequest == requested
          ? null
          : '${requested.label}暂不可用，已使用${qualityLabel(source.quality)}播放';
      await _serial(() async {
        if (generation != _generation || _disposed) return;
        final mediaDuration = duration ?? song.duration;
        var applied = Duration.zero;
        while (generation == _generation &&
            !_disposed &&
            applied != _resumePosition) {
          final target = Duration(
            milliseconds: (_resumePosition ?? Duration.zero).inMilliseconds
                .clamp(
                  0,
                  mediaDuration?.inMilliseconds ??
                      (_resumePosition ?? Duration.zero).inMilliseconds,
                ),
          );
          _resumePosition = target;
          await engine.seek(target);
          applied = target;
        }
        if (generation != _generation || _disposed) return;
        _engineGeneration = generation;
        _activeSource = loadedSource;
        _emit(
          loading: false,
          duration: mediaDuration,
          position: _resumePosition,
          quality: loadedSource.quality,
          requestedQuality: actualRequest,
          qualityError: qualityError,
        );
        _resumePosition = null;
        if (_intentPlaying) unawaited(_startEngine(generation));
      });
      if (generation == _generation) _prefetchRadio();
    } catch (error) {
      if (generation != _generation || _disposed) return;
      _intentPlaying = false;
      _emit(
        playing: false,
        loading: false,
        error: error is MusicFailure ? error.message : '无法播放这首歌，请稍后重试',
      );
    }
  }

  /// Resolve first so an unavailable quality never interrupts the current audio.
  Future<void> changeQuality(AudioQuality quality) async {
    if (_disposed || _state.song == null || _activeSource == null) return;
    if (_state.pendingQuality == quality) return;
    final generation = _generation;
    final request = ++_qualityGeneration;
    final song = _state.song!;
    bool current() => !_disposed && generation == _generation;
    bool latest() => current() && request == _qualityGeneration;
    _emit(
      pendingQuality: quality,
      clearQualityError: true,
      error: _state.error,
    );
    try {
      await _stream(
        song,
        quality,
        isCurrent: latest,
        load: (source) async {
          var accepted = false;
          await _serial(() async {
            if (!latest()) return;
            final previous = _activeSource!;
            final oldDuration = _state.duration;
            final oldQuality = _state.quality;
            _replacementGeneration = generation;
            _replacementPosition = _state.position;
            _engineGeneration = -1;
            _emit(loading: true);

            Future<void> seekReplacement(Duration? duration) async {
              Duration? applied;
              while (current() && applied != _replacementPosition) {
                applied = _replacementPosition ?? Duration.zero;
                final target = Duration(
                  milliseconds: applied.inMilliseconds.clamp(
                    0,
                    duration?.inMilliseconds ?? applied.inMilliseconds,
                  ),
                );
                if (_replacementPosition == applied) {
                  _replacementPosition = target;
                }
                await engine.seek(target);
                applied = target;
              }
            }

            Future<void> restore() async {
              if (!current()) return;
              final duration = await engine.load(
                previous.uri,
                headers: previous.headers.isEmpty ? null : previous.headers,
              );
              if (!current()) return;
              await seekReplacement(duration ?? oldDuration);
              if (!current()) return;
              _engineGeneration = generation;
              _activeSource = previous;
              _emit(
                playing: false,
                loading: false,
                duration: duration ?? oldDuration,
                position: _replacementPosition,
                quality: oldQuality,
              );
              if (_intentPlaying) unawaited(_startEngine(generation));
            }

            try {
              await engine.pause();
              if (!latest()) {
                await restore();
                return;
              }
              final duration = await engine.load(
                source.uri,
                headers: source.headers.isEmpty ? null : source.headers,
              );
              if (!latest()) {
                await restore();
                return;
              }
              await seekReplacement(duration ?? oldDuration);
              if (!latest()) {
                await restore();
                return;
              }
              _activeSource = source;
              _engineGeneration = generation;
              _emit(
                playing: false,
                loading: false,
                position: _replacementPosition,
                duration: duration ?? oldDuration,
                quality: source.quality,
                requestedQuality: quality,
                preferredQuality: quality,
                clearPendingQuality: true,
                clearQualityError: true,
              );
              if (_intentPlaying) unawaited(_startEngine(generation));
              accepted = true;
              // Writes are ordered even when successive choices resolve quickly.
              final writeQuality = saveQuality;
              final saved = _preferenceTail.then(
                (_) => writeQuality?.call(quality),
              );
              _preferenceTail = saved.catchError((Object _) {});
              unawaited(
                saved.catchError((Object _) {
                  if (latest()) _emit(qualityError: '音质已切换，但偏好保存失败');
                }),
              );
            } catch (_) {
              try {
                await restore();
                if (latest()) {
                  _emit(
                    clearPendingQuality: true,
                    qualityError: '此音质暂时无法解码或加载，已恢复原音质',
                  );
                }
              } catch (_) {
                if (current()) {
                  _intentPlaying = false;
                  _activeSource = null;
                  _emit(
                    playing: false,
                    loading: false,
                    clearPendingQuality: true,
                    error: '音频恢复失败，请点击播放重试',
                    qualityError: '音质切换失败',
                  );
                }
              }
            } finally {
              if (_replacementGeneration == generation) {
                _replacementGeneration = null;
                _replacementPosition = null;
              }
            }
          });
          return accepted;
        },
      );
    } catch (error) {
      if (!latest()) return;
      _emit(
        clearPendingQuality: true,
        error: _state.error,
        qualityError: error is MusicFailure ? error.message : '音质切换失败，请稍后重试',
      );
    }
  }

  void _handleEngineFailure() {
    if (_disposed || _engineGeneration != _generation) return;
    final sourceId = _activeSource?.sourceId;
    if (sourceId != null && streamResolver != null && _state.song != null) {
      // Keep failed sources excluded for this song, so stream errors cannot loop.
      unawaited(
        _select(
          _state.index,
          position: _state.position,
          play: _intentPlaying,
          failedSourceIds: {..._failedSourceIds, sourceId},
        ),
      );
      return;
    }
    _intentPlaying = false;
    _emit(playing: false, loading: false, error: '音频播放失败，请重试或切换歌曲');
  }

  Future<void> _startEngine(int generation) async {
    if (generation != _generation || _disposed || !_intentPlaying) return;
    _enginePaused = false;
    _emit(error: _state.error);
    try {
      await engine.play();
    } catch (_) {
      if (generation == _generation) _handleEngineFailure();
    }
  }

  void _onEngine(EngineEvent event) {
    if (_engineGeneration != _generation || _disposed) return;
    // Internal pause/load events are generation-filtered. A pause from a valid
    // engine (headset removal/focus loss) must still release the media service.
    _enginePaused = !event.playing && !event.buffering && !event.completed;
    _emit(
      playing: event.playing && !event.completed,
      loading: event.buffering,
      position: event.position,
      duration: event.duration,
      error: _state.error,
      completed: event.completed,
    );
    if (event.completed && _completedGeneration != _generation) {
      _completedGeneration = _generation;
      if (_intentPlaying) unawaited(next(natural: true));
    }
  }

  Future<void> toggle() =>
      _intentPlaying && !_state.completed ? pause() : play();

  Future<void> play() async {
    if (_state.radio.active && (_state.song == null || _state.completed)) {
      _intentPlaying = true;
      return _nextRadio(natural: false);
    }
    if (_state.song == null || _disposed) return;
    _intentPlaying = true;
    if (_state.loading) {
      _enginePaused = false;
      _emit(error: _state.error);
      return;
    }
    if (_state.completed) {
      await _select(_state.index);
      return;
    }
    if (_state.error != null || _activeSource == null) {
      await _select(_state.index, position: _state.position);
      return;
    }
    if (_engineGeneration == _generation) await _startEngine(_generation);
  }

  Future<void> pause() async {
    _radioStartPlaying = false;
    _intentPlaying = false;
    _emit(playing: false, error: _state.error);
    try {
      await engine.pause();
    } catch (_) {
      _emit(error: '暂停失败，请重试');
    }
    await checkpoint();
  }

  Future<void> next({bool natural = false}) async {
    if (_state.radio.active) return _nextRadio(natural: natural);
    if (!natural) _cancelPendingRadio();
    if (_state.queue.isEmpty || _disposed) return;
    if (_state.repeat == RepeatMode.sequence &&
        _state.index == _state.queue.length - 1) {
      await _finishAtBoundary(natural: natural);
      return;
    }
    if (_state.repeat == RepeatMode.shuffle) {
      final shuffle =
          (_state.shuffle ??
                  ShuffleState.start(
                    _entryIds,
                    _state.queue[_state.index].entryId,
                    _random,
                  ))
              .next(_entryIds, _random);
      await _select(
        _state.queue.indexWhere((e) => e.entryId == shuffle.current),
        shuffle: shuffle,
      );
      return;
    }
    final index = natural && _state.repeat == RepeatMode.one
        ? _state.index
        : (_state.index + 1) % _state.queue.length;
    await _select(index);
  }

  Future<void> _finishAtBoundary({required bool natural}) async {
    final generation = ++_generation;
    ++_qualityGeneration;
    _engineGeneration = -1;
    _activeSource = null;
    _resumePosition = null;
    _intentPlaying = false;
    _emit(
      playing: false,
      loading: false,
      completed: natural || _state.completed,
      clearPendingQuality: true,
      clearQualityError: true,
    );
    try {
      await _serial(() async {
        if (generation == _generation) await engine.pause();
      });
    } catch (_) {
      if (generation == _generation) _emit(error: '暂停失败，请重试');
    }
    await checkpoint();
  }

  Future<void> previous() async {
    _cancelPendingRadio();
    if (_state.queue.isEmpty || _disposed) return;
    if (_state.position > const Duration(seconds: 3)) {
      await seek(Duration.zero);
      return;
    }
    if (_state.repeat == RepeatMode.sequence && _state.index == 0) {
      await seek(Duration.zero);
      return;
    }
    if (_state.repeat == RepeatMode.shuffle) {
      final previous = _state.shuffle?.previous();
      if (previous == null || identical(previous, _state.shuffle)) {
        await seek(Duration.zero);
      } else {
        await _select(
          _state.queue.indexWhere((e) => e.entryId == previous.current),
          shuffle: previous,
        );
      }
      return;
    }
    await _select(
      (_state.index - 1 + _state.queue.length) % _state.queue.length,
    );
  }

  void setRepeat(RepeatMode mode) {
    if (_state.radio.active) return;
    if (_disposed || mode == _state.repeat) return;
    final shuffle = mode == RepeatMode.shuffle && _state.song != null
        ? ShuffleState.start(
            _entryIds,
            _state.queue[_state.index].entryId,
            _random,
          )
        : null;
    _emit(
      repeat: mode,
      shuffle: shuffle,
      clearShuffle: shuffle == null,
      error: _state.error,
    );
  }

  void cycleRepeat() => setRepeat(
    RepeatMode.values[(_state.repeat.index + 1) % RepeatMode.values.length],
  );

  Future<void> seek(Duration value) async {
    if (_replacementGeneration == _generation) {
      _replacementPosition = value < Duration.zero ? Duration.zero : value;
      _emit(position: _replacementPosition, completed: false);
      await checkpoint();
      return;
    }
    if (_state.song == null || _disposed) return;
    final generation = _generation;
    final duration = _state.duration;
    final target = Duration(
      milliseconds: value.inMilliseconds.clamp(
        0,
        duration?.inMilliseconds ?? value.inMilliseconds,
      ),
    );
    if (_engineGeneration != _generation) {
      _resumePosition = target;
      _emit(position: target, completed: false);
      await checkpoint();
      return;
    }
    try {
      await _serial(() async {
        if (generation != _generation) return;
        await engine.seek(target);
        if (generation == _generation) {
          _emit(position: target, completed: false);
        }
      });
    } catch (_) {
      if (generation == _generation) _emit(error: '跳转进度失败，请重试');
    }
    await checkpoint();
  }

  Future<void> stop() async {
    _discardRadio();
    ++_generation;
    ++_qualityGeneration;
    _engineGeneration = -1;
    _activeSource = null;
    _resumePosition = null;
    _intentPlaying = false;
    _emit(
      queue: const [],
      index: -1,
      playing: false,
      loading: false,
      position: Duration.zero,
      reset: true,
      clearPendingQuality: true,
      clearQualityError: true,
      clearShuffle: true,
    );
    try {
      await _serial(engine.stop);
    } catch (_) {
      _emit(error: '停止播放失败，请重试');
    } finally {
      await persistence?.flush();
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    ++_generation;
    ++_radioGeneration;
    await checkpoint();
    await _subscription.cancel();
    await _engineTail;
    await engine.dispose();
    await _changes.close();
  }
}
