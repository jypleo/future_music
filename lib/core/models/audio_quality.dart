enum AudioQuality {
  standard('standard', '标准', '节省流量 · 最高 128 kbps', 128000),
  higher('higher', '较高', '兼顾音质与流量 · 最高 192 kbps', 192000),
  exhigh('exhigh', '极高', 'HQ · 最高 320 kbps', 320000),
  lossless('lossless', '无损', 'SQ · 保留更多声音细节'),
  hires('hires', '高解析度无损', 'Hi-Res · 以实际音源规格为准'),
  jyeffect('jyeffect', '高清臻音', 'Spatial Audio'),
  sky('sky', '沉浸环绕声', 'Surround Audio'),
  jymaster('jymaster', '超清母带', 'Master'),
  vivid('vivid', '臻音全景声', 'Audio Vivid · 需要设备支持');

  const AudioQuality(this.level, this.label, this.description, [this.bitrate]);
  final String level;
  final String label;
  final String description;
  final int? bitrate;

  /// Spatial/master formats try ordinary lossless formats, never other effects.
  Iterable<AudioQuality> get playbackFallbacks sync* {
    yield this;
    switch (this) {
      case jyeffect || sky || jymaster || vivid:
        yield hires;
        yield lossless;
        yield exhigh;
        yield higher;
        yield standard;
      case hires:
        yield lossless;
        yield exhigh;
        yield higher;
        yield standard;
      case lossless:
        yield exhigh;
        yield higher;
        yield standard;
      case exhigh:
        yield higher;
        yield standard;
      case higher:
        yield standard;
      case standard:
        break;
    }
  }

  static AudioQuality? fromLevel(String? level) {
    for (final quality in values) {
      if (quality.level == level) return quality;
    }
    return null;
  }
}

String qualityLabel(String? level) =>
    AudioQuality.fromLevel(level)?.label ?? '音质未知';
