import 'dart:typed_data';

import 'audio_quality.dart';
import 'catalog.dart';
import 'charts.dart';
import 'music.dart';
import 'music_source.dart';
import 'radio.dart';

enum MusicPlatform {
  netease('网易云音乐'),
  qq('QQ 音乐'),
  soda('汽水音乐');

  const MusicPlatform(this.label);
  final String label;
  bool get isNetease => this == netease;
  bool get isQq => this == qq;
  bool get isSoda => this == soda;
  bool get supportsPhoneLogin => this == netease;
  bool get supportsFmModes => this == netease || this == soda;
  bool get commentWriting => this == netease;
  bool get playlistSubscription => this == netease || this == soda;

  /// 本地存储文件前缀（网易云保持空前缀以兼容历史数据）。
  String get storagePrefix => switch (this) {
    netease => '',
    qq => 'qq-',
    soda => 'soda-',
  };

  /// 音质偏好持久化键名。
  String get qualityPreferenceKey => switch (this) {
    netease => 'playback.preferredQuality',
    qq => 'qq.playback.preferredQuality',
    soda => 'soda.playback.preferredQuality',
  };

  /// 第三方 LX 音源脚本对应的平台源键。
  String get lxSourceKey => switch (this) {
    netease => 'wy',
    qq => 'tx',
    soda => 'qs',
  };

  /// 电台/推荐流导航标签。
  String get radioLabel => switch (this) {
    netease => '私人 FM',
    qq => '猜你喜欢',
    soda => '听歌模式',
  };

  /// 每日推荐页标题。
  String get dailyTitle => switch (this) {
    netease => '每日推荐',
    qq || soda => '推荐歌曲',
  };

  /// 登录入口标题。
  String get loginTitle => switch (this) {
    netease => '登录网易云音乐',
    qq => '登录 QQ 音乐',
    soda => '登录汽水音乐',
  };

  List<AudioQuality> get qualities => switch (this) {
    netease => AudioQuality.values,
    qq => [
      AudioQuality.hires,
      AudioQuality.lossless,
      AudioQuality.exhigh,
      AudioQuality.higher,
      AudioQuality.standard,
    ],
    soda => [
      AudioQuality.hires,
      AudioQuality.lossless,
      AudioQuality.vivid,
      AudioQuality.exhigh,
      AudioQuality.higher,
      AudioQuality.standard,
    ],
  };
}

/// 平台实体 ID 命名空间识别：QQ 使用 `qq:`，汽水使用 `soda:`，其余为网易云数字 ID。
MusicPlatform platformForId(String id) {
  if (id.startsWith('qq:')) return MusicPlatform.qq;
  if (id.startsWith('soda:')) return MusicPlatform.soda;
  return MusicPlatform.netease;
}

enum QqLoginMethod {
  qq('QQ 扫码'),
  wechat('微信扫码'),
  app('QQ 音乐 App 授权');

  const QqLoginMethod(this.label);
  final String label;
}

abstract interface class QqLoginMethods {
  Future<LoginQr> createQqLoginQr(QqLoginMethod method);
}

class LoginQr {
  const LoginQr({
    required this.key,
    required this.instruction,
    this.url,
    this.image,
    this.externalAppUrl,
  });
  final String key;
  final String instruction;
  final String? url;
  final Uint8List? image;
  final Uri? externalAppUrl;
}

/// Platform protocol, credentials and catalog mapping live behind this adapter.
abstract interface class PlatformRepository
    implements
        MusicRepository,
        LibraryRepository,
        PlaylistEditingRepository,
        CatalogRepository,
        ChartsRepository,
        CommentRepository,
        RadioRepository,
        SourceTrackRepository {
  MusicPlatform get platform;
  Future<void> initialize();
  String get playbackScope;
  set onPlaybackScopeChanged(void Function(String scope)? callback);
  Future<Profile?> account();
  Future<LoginQr> createLoginQr();

  /// 800 expired/refused, 801 waiting, 802 scanned, 803 accepted.
  Future<int> pollLoginQr(String key);
  void cancelLogin();
  Future<void> logout();
}
