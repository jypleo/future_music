import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart' as audio;

import 'playback_coordinator.dart';
import '../network/netease_headers.dart';

const _foregroundChannel = MethodChannel('futuremusic/audio_foreground');

final _qqArtworkHeaders = Map<String, String>.unmodifiable({
  ...neteaseArtworkHeaders,
  'Referer': 'https://y.qq.com/',
});

const _sodaArtworkHeaders = {'User-Agent': neteaseUserAgent};

bool _isSodaArtworkHost(String host) =>
    host.endsWith('.byteimg.com') ||
    host.endsWith('.douyinpic.com') ||
    host.endsWith('.pstatp.com') ||
    host.endsWith('.ibytedtos.com') ||
    host.endsWith('.snssdk.com');

Map<String, String> _artworkHeadersFor(Uri? artwork) {
  if (artwork != null) {
    if (artwork.host == 'y.gtimg.cn' || artwork.host.endsWith('.qq.com')) {
      return _qqArtworkHeaders;
    }
    if (_isSodaArtworkHost(artwork.host)) {
      return _sodaArtworkHeaders;
    }
  }
  return neteaseArtworkHeaders;
}

class JustAudioEngine implements PlaybackEngine {
  final _player = audio.AudioPlayer();
  final _events = StreamController<EngineEvent>.broadcast();
  final _subscriptions = <StreamSubscription<dynamic>>[];
  JustAudioEngine() {
    void publish() => _events.add(
      EngineEvent(
        playing: _player.playing,
        buffering:
            _player.processingState == audio.ProcessingState.loading ||
            _player.processingState == audio.ProcessingState.buffering,
        completed: _player.processingState == audio.ProcessingState.completed,
        position: _player.position,
        duration: _player.duration,
      ),
    );
    _subscriptions.add(_player.playerStateStream.listen((_) => publish()));
    _subscriptions.add(_player.positionStream.listen((_) => publish()));
    _subscriptions.add(
      _player.errorStream.listen(
        (error) => _events.addError(const AudioFailure()),
      ),
    );
  }
  @override
  Stream<EngineEvent> get events => _events.stream;
  @override
  Future<Duration?> load(Uri uri, {Map<String, String>? headers}) {
    if (uri.scheme == 'file') {
      return _player.setFilePath(uri.toFilePath());
    }
    return _player.setUrl(
      uri.toString(),
      headers: headers == null || headers.isEmpty ? null : headers,
    );
  }

  @override
  Future<void> play() async {
    // just_audio 的 play() 会等到整曲结束或暂停才完成，此处非阻塞启动并转发异常。
    unawaited(
      _player.play().catchError((Object _) {
        if (!_events.isClosed) _events.addError(const AudioFailure());
      }),
    );
  }

  @override
  Future<void> pause() => _player.pause();
  @override
  Future<void> seek(Duration position) => _player.seek(position);
  @override
  Future<void> setVolume(double volume) => _player.setVolume(volume);
  @override
  Future<void> stop() => _player.stop();
  @override
  Future<void> dispose() async {
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await _player.dispose();
    await _events.close();
  }
}

class AudioFailure implements Exception {
  const AudioFailure();
}

class MusicAudioHandler extends BaseAudioHandler {
  MusicAudioHandler(this.coordinator, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now {
    _subscription = coordinator.changes.listen(_publish);
    _publish(coordinator.state);
  }
  final PlaybackCoordinator coordinator;
  final DateTime Function() _clock;
  late final StreamSubscription<PlaybackSnapshot> _subscription;
  List<QueueEntry>? _publishedQueue;
  String? _lastMediaId;
  AudioProcessingState? _lastProcessingState;
  bool? _lastPlaying;
  int? _lastQueueIndex;
  AudioServiceRepeatMode? _lastRepeatMode;
  AudioServiceShuffleMode? _lastShuffleMode;
  String? _lastErrorMessage;
  Duration? _lastPosition;
  DateTime? _lastPositionAt;

  void _publish(PlaybackSnapshot state) {
    final song = state.song;
    final mediaPlaying = song != null && state.mediaPlaying;
    String? currentMediaId;
    if (song == null) {
      if (mediaItem.value != null) mediaItem.add(null);
      if (_publishedQueue != null && _publishedQueue!.isNotEmpty) {
        queue.add([]);
      }
    } else {
      currentMediaId = '${state.queue[state.index].entryId}';
      final artHeaders = _artworkHeadersFor(song.artwork);
      if (mediaItem.value?.id != currentMediaId ||
          mediaItem.value?.duration != state.duration ||
          !mapEquals(mediaItem.value?.artHeaders, artHeaders)) {
        mediaItem.add(
          MediaItem(
            id: currentMediaId,
            title: song.name,
            artist: song.artist,
            album: song.album,
            artUri: song.artwork,
            artHeaders: artHeaders,
            duration: state.duration,
          ),
        );
      }
      if (!identical(_publishedQueue, state.queue)) {
        queue.add(
          state.queue
              .map(
                (entry) => MediaItem(
                  id: '${entry.entryId}',
                  title: entry.song.name,
                  artist: entry.song.artist,
                  album: entry.song.album,
                  artUri: entry.song.artwork,
                  artHeaders: _artworkHeadersFor(entry.song.artwork),
                  duration: entry.song.duration,
                ),
              )
              .toList(),
        );
      }
    }
    _publishedQueue = state.queue;

    final processingState = song == null
        ? AudioProcessingState.idle
        : state.error != null
        ? AudioProcessingState.error
        : state.loading
        ? AudioProcessingState.buffering
        : state.completed
        ? AudioProcessingState.completed
        : AudioProcessingState.ready;
    final repeatMode = switch (state.repeat) {
      RepeatMode.queue => AudioServiceRepeatMode.all,
      RepeatMode.one => AudioServiceRepeatMode.one,
      _ => AudioServiceRepeatMode.none,
    };
    final shuffleMode = state.repeat == RepeatMode.shuffle
        ? AudioServiceShuffleMode.all
        : AudioServiceShuffleMode.none;
    final queueIndex = state.index < 0 ? null : state.index;
    final now = _clock();

    // 仅当状态变化或进度发生跳变（如 seek）时更新系统 MediaSession，避免每 200ms 刷新导致通知栏点击丢失。
    final stateUnchanged =
        _lastMediaId == currentMediaId &&
        _lastProcessingState == processingState &&
        _lastPlaying == mediaPlaying &&
        _lastQueueIndex == queueIndex &&
        _lastRepeatMode == repeatMode &&
        _lastShuffleMode == shuffleMode &&
        _lastErrorMessage == state.error;
    if (stateUnchanged && _lastPosition != null && _lastPositionAt != null) {
      final expected =
          mediaPlaying && processingState == AudioProcessingState.ready
          ? _lastPosition! + now.difference(_lastPositionAt!)
          : _lastPosition!;
      final threshold =
          mediaPlaying && processingState == AudioProcessingState.ready
          ? const Duration(milliseconds: 800)
          : const Duration(milliseconds: 250);
      if ((state.position - expected).abs() < threshold) {
        return;
      }
    }

    _lastMediaId = currentMediaId;
    _lastProcessingState = processingState;
    _lastPlaying = mediaPlaying;
    _lastQueueIndex = queueIndex;
    _lastRepeatMode = repeatMode;
    _lastShuffleMode = shuffleMode;
    _lastErrorMessage = state.error;
    _lastPosition = state.position;
    _lastPositionAt = now;

    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          mediaPlaying ? MediaControl.pause : MediaControl.play,
          MediaControl.skipToNext,
          MediaControl.stop,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.setRepeatMode,
          MediaAction.setShuffleMode,
        },
        repeatMode: repeatMode,
        shuffleMode: shuffleMode,
        androidCompactActionIndices: const [0, 1, 2],
        processingState: processingState,
        playing: mediaPlaying,
        updatePosition: state.position,
        queueIndex: queueIndex,
        errorCode: state.error == null ? null : 1,
        errorMessage: state.error,
      ),
    );
  }

  @override
  Future<void> play() => coordinator.play();
  @override
  Future<void> pause() => coordinator.pause();
  @override
  Future<void> seek(Duration position) => coordinator.seek(position);
  @override
  Future<void> skipToNext() => coordinator.next();
  @override
  Future<void> skipToPrevious() => coordinator.previous();
  @override
  Future<void> skipToQueueItem(int index) => coordinator.select(index);
  @override
  Future<void> stop() async {
    await coordinator.stop();
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        await _foregroundChannel.invokeMethod<void>('stopForegroundRemove');
      } catch (_) {
        // 后台无 Activity 绑定时 AudioService.stopSelf() 会直接触发 onDestroy 清理通知。
      }
    }
  }

  @override
  Future<void> onTaskRemoved() async {
    // 暂停状态下划掉最近任务时自动停止服务并移除通知；正在播放时保留后台续播。
    if (!coordinator.state.mediaPlaying) {
      await stop();
    }
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    coordinator.setRepeat(switch (repeatMode) {
      AudioServiceRepeatMode.one => RepeatMode.one,
      AudioServiceRepeatMode.all ||
      AudioServiceRepeatMode.group => RepeatMode.queue,
      AudioServiceRepeatMode.none =>
        coordinator.state.repeat == RepeatMode.shuffle
            ? RepeatMode.shuffle
            : RepeatMode.sequence,
    });
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    if (shuffleMode != AudioServiceShuffleMode.none) {
      coordinator.setRepeat(RepeatMode.shuffle);
    } else if (coordinator.state.repeat == RepeatMode.shuffle) {
      coordinator.setRepeat(RepeatMode.sequence);
    }
  }

  Future<void> dispose() => _subscription.cancel();
}

Future<MusicAudioHandler> initializeAudio(
  PlaybackCoordinator coordinator,
) async {
  // 暂停期间保持前台服务存活，防止 HyperOS 后台冻结进程及 Android 12+ 后台重启前台服务异常。
  final handler = await AudioService.init<MusicAudioHandler>(
    builder: () => MusicAudioHandler(coordinator),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'dev.wyny.mygo.music',
      androidNotificationChannelName: '音乐播放',
      androidNotificationOngoing: false,
      androidStopForegroundOnPause: false,
    ),
  );
  final session = await AudioSession.instance;
  await session.configure(const AudioSessionConfiguration.music());
  return handler;
}
