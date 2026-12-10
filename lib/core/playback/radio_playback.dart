part of 'playback_coordinator.dart';

/// Radio sources share the coordinator's queue, audio, system controls and
/// generation barriers. The suspended ordinary queue is the disk checkpoint.
extension RadioPlaybackCommands on PlaybackCoordinator {
  void _cancelPendingRadio() {
    if (_state.radio.pending == null) return;
    ++_radioGeneration;
    _radioFetch = null;
    _radioNext = null;
    _refillAtEntry = null;
    _emit(
      radio: RadioPlayback(mode: _state.radio.mode),
      error: _state.error,
    );
  }

  void _discardRadio() {
    final repeat = _ordinaryQueue?.repeat;
    ++_radioGeneration;
    _ordinaryQueue = null;
    _radioFeed = null;
    _radioTrash = null;
    _radioFetch = null;
    _radioNext = null;
    _refillAtEntry = null;
    _radioSeen.clear();
    _radioTrashed.clear();
    if (_state.radio.active || _state.radio.pending != null) {
      _emit(
        radio: const RadioPlayback(),
        repeat: repeat,
        clearShuffle: _state.radio.active,
        savePlayback: false,
      );
    }
  }

  Future<void> startRadio(
    RadioMode mode,
    Future<RadioStart> Function() prepare,
  ) async {
    if (_disposed || _state.radio.pending == mode) return;
    if (_state.radio.mode == mode && _state.radio.pending == null) {
      if (_state.song == null) {
        await _nextRadio(natural: false);
      } else {
        await play();
      }
      return;
    }
    final generation = ++_radioGeneration;
    _radioStartPlaying = true;
    final previous = _state.radio;
    _radioFetch = null;
    _radioNext = null;
    _emit(
      radio: RadioPlayback(mode: previous.mode, pending: mode),
    );
    try {
      final start = await prepare();
      if (_disposed || generation != _radioGeneration) return;
      final unique = <String>{};
      final songs = start.songs.where((song) => unique.add(song.id)).toList();
      if (songs.isEmpty) throw const MusicFailure('暂时没有可播放的推荐，请重试');
      _checkQueueSize(songs.length);
      _ordinaryQueue ??= _state;
      final continueCurrent =
          start.continueSongId != null &&
          _state.song?.id == start.continueSongId &&
          songs.first.id == start.continueSongId;
      final keep = continueCurrent ? _state.queue[_state.index] : null;
      _radioFeed = start.feed;
      _radioTrash = start.trash;
      _radioSeen
        ..clear()
        ..addAll(unique);
      _radioTrashed.clear();
      _refillAtEntry = null;
      final queue = List<QueueEntry>.unmodifiable([
        ?keep,
        for (final song in songs.skip(keep == null ? 0 : 1))
          QueueEntry(_entryId++, song),
      ]);
      _emit(
        queue: queue,
        index: 0,
        repeat: RepeatMode.sequence,
        clearShuffle: true,
        radio: RadioPlayback(mode: mode),
      );
      if (!continueCurrent) await _select(0, play: _radioStartPlaying);
      if (generation == _radioGeneration) _prefetchRadio();
    } catch (error) {
      if (_disposed || generation != _radioGeneration) return;
      _emit(
        radio: RadioPlayback(
          mode: previous.mode,
          error: error is MusicFailure ? error.message : '推荐暂时无法加载，请重试',
        ),
        error: _state.error,
      );
    }
  }

  void _prefetchRadio() {
    if (!_state.radio.active ||
        _state.radio.pending != null ||
        _state.queue.length - _state.index > 2 ||
        _state.queue.isEmpty ||
        _state.radio.error != null) {
      return;
    }
    final entry = _state.queue[_state.index].entryId;
    if (_refillAtEntry == entry) return;
    _refillAtEntry = entry;
    unawaited(_fillRadio());
  }

  Future<void> _fillRadio() {
    if (_radioFetch != null) return _radioFetch!;
    final feed = _radioFeed;
    final mode = _state.radio.mode;
    if (feed == null || mode == null || _state.radio.pending != null) {
      return Future.value();
    }
    final generation = _radioGeneration;
    final last = _state.queue.isEmpty ? '' : _state.queue.last.song.id;
    final done = Completer<void>();
    _radioFetch = done.future;
    _emit(
      radio: RadioPlayback(
        mode: mode,
        fetching: true,
        trashing: _state.radio.trashing,
      ),
      error: _state.error,
    );
    unawaited(() async {
      try {
        final songs = await feed(last);
        if (_disposed || generation != _radioGeneration) return;
        final fresh = <Song>[];
        for (final song in songs) {
          if (!_radioTrashed.contains(song.id) && _radioSeen.add(song.id)) {
            fresh.add(song);
          }
        }
        if (fresh.isEmpty) throw const MusicFailure('暂时没有新的推荐，点击下一首重试');
        // Keep recent history without growing an endless queue indefinitely.
        final drop = max(0, _state.index - 20);
        final queue = List<QueueEntry>.unmodifiable([
          ..._state.queue.skip(drop),
          for (final song in fresh.take(100)) QueueEntry(_entryId++, song),
        ]);
        while (_radioSeen.length > 1000) {
          _radioSeen.remove(_radioSeen.first);
        }
        _emit(
          queue: queue,
          index: _state.index - drop,
          radio: RadioPlayback(mode: mode, trashing: _state.radio.trashing),
          error: _state.error,
        );
      } catch (error) {
        if (_disposed || generation != _radioGeneration) return;
        _emit(
          radio: RadioPlayback(
            mode: mode,
            trashing: _state.radio.trashing,
            error: error is MusicFailure ? error.message : '推荐加载失败，点击下一首重试',
          ),
          error: _state.error,
        );
      } finally {
        if (generation == _radioGeneration) _radioFetch = null;
        done.complete();
      }
    }());
    return done.future;
  }

  Future<void> retryRadioFeed() => _fillRadio();

  Future<void> _nextRadio({required bool natural}) {
    if (_radioNext != null) return _radioNext!;
    final generation = _radioGeneration;
    if (!natural) _intentPlaying = true;
    final done = Completer<void>();
    _radioNext = done.future;
    unawaited(() async {
      try {
        if (_state.index + 1 >= _state.queue.length &&
            (!natural || _state.radio.error == null)) {
          await _fillRadio();
        }
        if (_disposed ||
            generation != _radioGeneration ||
            _state.radio.pending != null) {
          return;
        }
        if (_state.index + 1 < _state.queue.length) {
          await _select(_state.index + 1, play: _intentPlaying);
          if (generation == _radioGeneration) _prefetchRadio();
        } else {
          await _finishAtBoundary(natural: natural);
        }
      } finally {
        if (generation == _radioGeneration) _radioNext = null;
        done.complete();
      }
    }());
    return done.future;
  }

  Future<void> trashRadioSong() async {
    final trash = _radioTrash;
    final song = _state.song;
    if (trash == null ||
        song == null ||
        _state.radio.busy ||
        !_state.radio.active) {
      return;
    }
    final generation = _radioGeneration;
    final entry = _state.queue[_state.index].entryId;
    final mode = _state.radio.mode;
    _emit(
      radio: RadioPlayback(mode: mode, trashing: true),
      error: _state.error,
    );
    try {
      await trash(song.id);
      if (_disposed || generation != _radioGeneration) return;
      _radioTrashed.add(song.id);
      if (_state.queue[_state.index].entryId == entry) {
        await _nextRadio(natural: false);
      }
      if (_disposed || generation != _radioGeneration) return;
      final current = _state.song?.id;
      if (current == song.id) {
        ++_generation;
        _engineGeneration = -1;
        _activeSource = null;
        _intentPlaying = false;
        await _serial(engine.stop);
        if (generation != _radioGeneration) return;
      }
      final queue = _state.queue
          .where((item) => item.song.id != song.id)
          .toList();
      _emit(
        queue: List.unmodifiable(queue),
        index: queue.indexWhere((item) => item.song.id == current),
        playing: current == song.id ? false : _state.playing,
        radio: RadioPlayback(mode: mode, error: _state.radio.error),
      );
    } catch (error) {
      if (_disposed || generation != _radioGeneration) return;
      _emit(
        radio: RadioPlayback(
          mode: mode,
          error: error is MusicFailure ? error.message : '暂时无法提交不喜欢，请重试',
        ),
        error: _state.error,
      );
    }
  }

  Future<void> exitRadio() async {
    if (!_state.radio.active && _state.radio.pending == null) return;
    final saved = _ordinaryQueue;
    final onlyPending = !_state.radio.active;
    _discardRadio();
    if (saved == null && onlyPending) return;
    final generation = ++_generation;
    ++_qualityGeneration;
    _engineGeneration = -1;
    _activeSource = null;
    _resumePosition = saved?.position;
    _intentPlaying = false;
    _emit(
      queue: saved?.queue ?? const [],
      index: saved?.index ?? -1,
      position: saved?.position ?? Duration.zero,
      duration: saved?.duration,
      repeat: saved?.repeat ?? RepeatMode.queue,
      shuffle: saved?.shuffle,
      clearShuffle: saved?.shuffle == null,
      completed: saved?.completed ?? false,
      playing: false,
      loading: false,
      reset: true,
      clearPendingQuality: true,
      clearQualityError: true,
    );
    try {
      await _serial(() async {
        if (generation == _generation) await engine.stop();
      });
    } catch (_) {
      if (generation == _generation) _emit(error: '停止电台失败，请重试');
    }
    await checkpoint();
  }
}
