import '../playback/playback_state.dart';
import 'playback_store.dart';

/// Serial checkpoints with a synchronous scope barrier against stale writes.
class PlaybackPersistence {
  PlaybackPersistence(this.store, this._scope, {DateTime Function()? now})
    : _now = now ?? DateTime.now;
  final PlaybackStore store;
  final DateTime Function() _now;
  void Function(String? message)? onNotice;
  String _scope;
  int _epoch = 0;
  int _revision = 0;
  PlaybackSnapshot? _lastQueued;
  Future<void> _tail = Future.value();

  Future<void> _enqueue(Future<void> Function() action) {
    final epoch = _epoch;
    _revision++;
    final next = _tail.then((_) async {
      if (epoch != _epoch) return;
      await action();
      if (epoch == _epoch) onNotice?.call(null);
    });
    _tail = next.catchError((Object _) {
      if (epoch == _epoch) onNotice?.call('播放记录保存失败，请检查设备存储');
    });
    return _tail;
  }

  void record(PlaybackSnapshot state, {bool force = false}) {
    final last = _lastQueued;
    if (!force &&
        last != null &&
        identical(last.queue, state.queue) &&
        last.index == state.index &&
        last.repeat == state.repeat &&
        last.completed == state.completed &&
        identical(last.shuffle, state.shuffle) &&
        last.duration == state.duration &&
        !(last.playing && !state.playing) &&
        (last.position - state.position).abs() < const Duration(seconds: 10)) {
      return;
    }
    _lastQueued = state;
    if (state.song == null) {
      _enqueue(store.clear);
    } else {
      final scope = _scope;
      final updatedAt = _now();
      _enqueue(
        () => store.write(PlaybackRecord(scope, state, updatedAt).encode()),
      );
    }
  }

  Future<PlaybackSnapshot?> restore() async {
    final revision = _revision;
    try {
      await _tail;
      final value = await store.read();
      if (revision != _revision || value == null) return null;
      final record = PlaybackRecord.decode(value);
      if (record.scope != _scope) {
        await _enqueue(store.clear);
        return null;
      }
      _lastQueued = record.snapshot;
      return record.snapshot;
    } on FormatException {
      if (revision != _revision) return null;
      await _enqueue(store.clear);
      onNotice?.call('上次播放记录已损坏，已重置播放列表');
      return null;
    } catch (_) {
      if (revision == _revision) onNotice?.call('暂时无法读取上次播放记录');
      return null;
    }
  }

  Future<void> changeScope(String scope) {
    _scope = scope;
    _epoch++;
    _lastQueued = null;
    return _enqueue(store.clear);
  }

  Future<void> flush() => _tail;
}
