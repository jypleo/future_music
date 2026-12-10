import 'dart:async';
import 'dart:convert';

import '../models/music.dart';
import 'song_catalog_links.dart';
import '../playback/playback_state.dart';
import 'playback_store.dart';

abstract interface class RecentHistoryStore {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> clear();
}

/// Reuses the atomic private-file writer, with an independent history file.
class FileRecentHistoryStore extends FilePlaybackStore
    implements RecentHistoryStore {
  FileRecentHistoryStore(super.file);
}

class RecentPlay {
  const RecentPlay(this.song, this.playedAt);
  final Song song;
  final DateTime playedAt;
}

class RecentHistoryState {
  const RecentHistoryState({this.entries = const [], this.error});
  final List<RecentPlay> entries;
  final String? error;
}

/// Records actual audible elapsed time, never progress jumps caused by seeking.
class RecentHistory {
  RecentHistory(
    this.store,
    this._scope, {
    DateTime Function()? now,
    Duration Function()? elapsed,
  }) : _now = now ?? DateTime.now,
       _elapsed = elapsed ?? _monotonicClock();

  static Duration Function() _monotonicClock() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  static const maxEntries = 500;
  final RecentHistoryStore store;
  final DateTime Function() _now;
  final Duration Function() _elapsed;
  String _scope;
  String get scope => _scope;
  int _epoch = 0;
  int _revision = 0;
  Future<void> _tail = Future.value();
  final _changes = StreamController<RecentHistoryState>.broadcast(sync: true);
  RecentHistoryState _state = const RecentHistoryState();
  RecentHistoryState get state => _state;
  Stream<RecentHistoryState> get changes => _changes.stream;
  (int, int)? _visit;
  Song? _song;
  Duration? _lastTick;
  Duration _listened = Duration.zero;
  bool _audible = false;
  bool _recorded = false;
  bool _disposed = false;

  void _emit(List<RecentPlay> entries, {String? error}) {
    if (_disposed) return;
    _state = RecentHistoryState(
      entries: List.unmodifiable(entries),
      error: error,
    );
    _changes.add(_state);
  }

  Future<void> _enqueue(Future<void> Function() action) {
    final epoch = _epoch;
    _revision++;
    final next = _tail.then((_) async {
      if (epoch != _epoch) return;
      await action();
      if (epoch == _epoch && _state.error != null) _emit(_state.entries);
    });
    _tail = next.catchError((Object _) {
      if (epoch == _epoch) {
        _emit(_state.entries, error: '最近播放保存失败，请检查设备存储');
      }
    });
    return _tail;
  }

  Future<void> restore() async {
    final epoch = _epoch;
    final revision = _revision;
    try {
      final raw = await store.read();
      if (epoch != _epoch ||
          revision != _revision ||
          _disposed ||
          raw == null) {
        return;
      }
      final json = jsonDecode(raw);
      if (json is! Map<String, dynamic> || json['schemaVersion'] != 1) {
        throw const FormatException('Invalid recent history');
      }
      if (json['accountScope'] != _scope) {
        await _enqueue(store.clear);
        return;
      }
      final rows = json['entries'];
      if (rows is! List || rows.length > maxEntries) {
        throw const FormatException('Invalid recent history size');
      }
      final ids = <String>{};
      final entries = <RecentPlay>[];
      String text(dynamic value) {
        if (value is! String || value.length > 8192) {
          throw const FormatException('Invalid recent song');
        }
        return value;
      }

      for (final row in rows) {
        if (row is! Map<String, dynamic>) {
          throw const FormatException('Invalid recent entry');
        }
        final id = text(row['songId']);
        if (id.isEmpty || !ids.add(id)) {
          throw const FormatException('Duplicate recent song');
        }
        final ms = row['durationMs'];
        if (ms != null && (ms is! int || ms < 0 || ms > 604800000)) {
          throw const FormatException('Invalid recent duration');
        }
        final artwork = Uri.tryParse(
          row['artwork'] == null ? '' : text(row['artwork']),
        );
        entries.add(
          RecentPlay(
            Song(
              id: id,
              name: text(row['name']),
              artist: text(row['artist']),
              album: text(row['album']),
              albumId: readSongCatalogLinks(row).albumId,
              artists: readSongCatalogLinks(row).artists,
              duration: ms == null ? null : Duration(milliseconds: ms as int),
              artwork:
                  artwork != null &&
                      artwork.hasAuthority &&
                      ['https', 'http'].contains(artwork.scheme)
                  ? artwork
                  : null,
            ),
            DateTime.parse(text(row['playedAt'])),
          ),
        );
      }
      _emit(entries);
    } on FormatException {
      if (epoch != _epoch || revision != _revision || _disposed) return;
      final clearing = _enqueue(store.clear);
      final clearingRevision = _revision;
      await clearing;
      if (epoch == _epoch && clearingRevision == _revision && !_disposed) {
        _emit([], error: '最近播放记录损坏，已重置');
      }
    } catch (_) {
      if (epoch == _epoch && revision == _revision) {
        _emit(_state.entries, error: '最近播放暂时无法读取，请稍后重试');
      }
    }
  }

  void observe(PlaybackSnapshot state, {required int generation}) {
    if (_disposed) return;
    final tick = _elapsed();
    if (_audible && _lastTick != null && !_recorded) {
      final delta = tick - _lastTick!;
      if (delta > Duration.zero) _listened += delta;
      if (_listened >= const Duration(seconds: 5) && _song != null) {
        _recorded = true;
        _emit(
          [
            RecentPlay(_song!, _now()),
            ..._state.entries.where((entry) => entry.song.id != _song!.id),
          ].take(maxEntries).toList(),
        );
        _save();
      }
    }
    final visit = state.song == null
        ? null
        : (state.queue[state.index].entryId, generation);
    if (_visit != visit) {
      _visit = visit;
      _listened = Duration.zero;
      _recorded = false;
    }
    _song = state.song;
    _lastTick = tick;
    _audible = state.playing && !state.loading && !state.completed;
  }

  void _save() {
    final value = jsonEncode({
      'schemaVersion': 1,
      'accountScope': _scope,
      'entries': [
        for (final entry in _state.entries)
          {
            'songId': entry.song.id,
            'name': entry.song.name,
            'artist': entry.song.artist,
            'album': entry.song.album,
            ...songCatalogLinks(entry.song),
            'artwork': entry.song.artwork?.toString(),
            'durationMs': entry.song.duration?.inMilliseconds,
            'playedAt': entry.playedAt.toUtc().toIso8601String(),
          },
      ],
    });
    _enqueue(() => store.write(value));
  }

  Future<void> clear() {
    _recorded = true;
    _emit([]);
    return _enqueue(store.clear);
  }

  /// The synchronous epoch barrier prevents old account writes from resurfacing.
  Future<void> changeScope(String scope) {
    _epoch++;
    _scope = scope;
    _visit = null;
    _song = null;
    _lastTick = null;
    _listened = Duration.zero;
    _audible = false;
    _recorded = false;
    _emit([]);
    return _enqueue(store.clear);
  }

  Future<void> flush() => _tail;
  Future<void> dispose() async {
    await flush();
    _disposed = true;
    await _changes.close();
  }
}
