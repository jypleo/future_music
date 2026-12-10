import '../models/music.dart';
import '../models/audio_quality.dart';
import '../models/radio.dart';
import 'shuffle_state.dart';

enum RepeatMode { queue, one, shuffle, sequence }

extension RepeatModeDescription on RepeatMode {
  String get label => switch (this) {
    RepeatMode.sequence => '顺序播放',
    RepeatMode.queue => '列表循环',
    RepeatMode.one => '单曲循环',
    RepeatMode.shuffle => '随机播放',
  };
  String get description => switch (this) {
    RepeatMode.sequence => '按列表顺序播放，播完最后一首停止',
    RepeatMode.queue => '播完列表后从第一首继续',
    RepeatMode.one => '当前歌曲自动重复，手动仍可切歌',
    RepeatMode.shuffle => '一轮内不重复，上一首返回播放历史',
  };
}

class QueueEntry {
  const QueueEntry(this.entryId, this.song);
  final int entryId;
  final Song song;
}

class PlaybackSnapshot {
  const PlaybackSnapshot({
    this.queue = const [],
    this.index = -1,
    this.playing = false,
    this.mediaPlaying = false,
    this.loading = false,
    this.position = Duration.zero,
    this.duration,
    this.error,
    this.quality,
    this.preferredQuality = AudioQuality.exhigh,
    this.requestedQuality = AudioQuality.exhigh,
    this.pendingQuality,
    this.qualityError,
    this.repeat = RepeatMode.queue,
    this.persistenceError,
    this.shuffle,
    this.completed = false,
    this.radio = const RadioPlayback(),
    this.volume = 1,
    this.volumeError,
  });
  final List<QueueEntry> queue;
  final int index;
  final bool playing;

  /// System playback intent stays active across internal loads and track endings.
  final bool mediaPlaying;
  final bool loading;
  final Duration position;
  final Duration? duration;
  final String? error;
  final String? quality;
  final AudioQuality preferredQuality;
  final AudioQuality requestedQuality;
  final AudioQuality? pendingQuality;
  final String? qualityError;
  final RepeatMode repeat;
  final String? persistenceError;
  final ShuffleState? shuffle;
  final bool completed;
  final RadioPlayback radio;
  final double volume;
  final String? volumeError;
  Song? get song =>
      index >= 0 && index < queue.length ? queue[index].song : null;
}
