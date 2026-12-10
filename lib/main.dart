import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';

import 'app/app.dart';
import 'app/startup.dart';
import 'app/debug_diagnostics.dart';
import 'app/providers.dart';
import 'app/theme_controller.dart';
import 'app/tv_mode_controller.dart';
import 'app/platform_controller.dart';
import 'app/music_source_controller.dart';
import 'core/sources/bundled_sources.dart';
import 'core/models/music_platform.dart';
import 'core/network/qq_repository.dart';
import 'core/network/netease_repository.dart';
import 'core/network/soda/soda_repository.dart';
import 'core/network/soda/soda_signer.dart';
import 'core/models/audio_quality.dart';
import 'core/playback/audio_adapter.dart';
import 'core/playback/playback_coordinator.dart';
import 'core/storage/quality_preferences.dart';
import 'core/storage/theme_preferences.dart';
import 'core/storage/tv_mode_preferences.dart';
import 'core/storage/playback_persistence.dart';
import 'core/storage/playback_store.dart';
import 'core/storage/recent_history.dart';
import 'features/library/update_setting.dart';

Future<void> main() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.light);
  binding.deferFirstFrame();
  runApp(
    StartupApp(
      initialize: initializeMusicApp,
      onVisualReady: binding.allowFirstFrame,
    ),
  );
}

Future<Widget> initializeMusicApp() async {
  SodaSignerConfig? sodaSignerConfig;
  try {
    final directory = await getApplicationSupportDirectory();
    sodaSignerConfig = SodaSignerConfig(
      store: FilePlaybackStore(File('${directory.path}/soda/signer.json')),
    );
  } catch (_) {
    // 目录不可用时使用内存默认签名配置。
  }
  final repositories = <MusicPlatform, PlatformRepository>{
    MusicPlatform.netease: NeteaseRepository(),
    MusicPlatform.qq: QqRepository(),
    MusicPlatform.soda: SodaRepository(signerConfig: sodaSignerConfig),
  };
  String? startupNotice;
  for (final repository in repositories.values) {
    try {
      await repository.initialize();
    } catch (_) {
      startupNotice = '本机凭据存储暂不可用，可继续以游客身份浏览';
    }
  }
  QualityPreferences? qualityPreferences;
  ThemePreferences? themePreferences;
  TvModePreferences? tvModePreferences;
  final isAndroidTv = await detectAndroidTv();
  try {
    qualityPreferences = QualityPreferences(
      await SharedPreferences.getInstance(),
    );
    themePreferences = ThemePreferences(qualityPreferences.preferences);
    tvModePreferences = TvModePreferences(qualityPreferences.preferences);
  } catch (_) {
    startupNotice = '本机偏好存储暂不可用，本次播放仍可正常使用';
  }
  final preferences = qualityPreferences?.preferences;
  final platform =
      MusicPlatform.values
          .where((p) => p.name == preferences?.getString('music.platform'))
          .firstOrNull ??
      MusicPlatform.netease;
  final repository = repositories[platform]!;
  MusicSourceController? sources;
  try {
    final directory = await getApplicationSupportDirectory();
    sources = MusicSourceController(
      store: FilePlaybackStore(File('${directory.path}/sources/config.json')),
      bundledSources: await loadBundledSources(rootBundle),
    );
    await sources.initialize();
  } catch (_) {
    startupNotice = '第三方音源配置暂不可用，可继续使用官方音源';
  }
  final playback = <MusicPlatform, PlatformPlayback>{};
  try {
    final directory = await getApplicationSupportDirectory();
    for (final entry in repositories.entries) {
      final prefix = entry.key.storagePrefix;
      playback[entry.key] = PlatformPlayback(
        quality: preferences == null
            ? null
            : QualityPreferences(
                preferences,
                key: entry.key.qualityPreferenceKey,
              ),
        persistence: PlaybackPersistence(
          FilePlaybackStore(
            File('${directory.path}/playback/${prefix}snapshot.json'),
          ),
          entry.value.playbackScope,
        ),
        history: RecentHistory(
          FileRecentHistoryStore(
            File('${directory.path}/library/${prefix}recent.json'),
          ),
          entry.value.playbackScope,
        ),
      );
    }
    for (final stores in playback.values) {
      await stores.history?.restore();
    }
  } catch (_) {
    startupNotice = '播放记录存储暂不可用，本次播放仍可正常使用';
  }
  final persistence = playback[platform]?.persistence;
  final recentHistory = playback[platform]?.history;
  final player = PlaybackCoordinator(
    repository,
    JustAudioEngine(),
    initialQuality:
        playback[platform]?.quality?.quality ??
        qualityPreferences?.quality ??
        AudioQuality.exhigh,
    saveQuality: playback[platform]?.quality?.save ?? qualityPreferences?.save,
    persistence: persistence,
    recentHistory: recentHistory,
    streamResolver: sources?.resolve,
    saveVolume: preferences == null
        ? null
        : (value) async {
            if (!await preferences.setDouble('playback.volume', value)) {
              throw StateError('无法保存音量');
            }
          },
  );
  final savedVolume = preferences?.get('playback.volume');
  if (savedVolume is num && savedVolume.isFinite) {
    await player.setVolume(savedVolume.toDouble());
  }
  sources?.beforeChange = player.pauseForSourceChange;
  final platforms = PlatformController(
    repositories: repositories,
    player: player,
    current: platform,
    playback: playback,
    preferences: preferences,
  );
  await player.restore();
  startupNotice = player.state.persistenceError ?? startupNotice;
  startupNotice = recentHistory?.state.error ?? startupNotice;
  if (kDebugMode) registerPlaybackDiagnostics(player);
  try {
    await initializeAudio(player);
  } catch (_) {
    startupNotice = '系统媒体服务初始化失败，后台控制暂不可用';
  }
  return ProviderScope(
    overrides: [
      platformControllerProvider.overrideWithValue(platforms),
      musicSourceControllerProvider.overrideWithValue(sources),
      playerProvider.overrideWithValue(player),
      themeStoreProvider.overrideWithValue(themePreferences),
      tvDeviceDetectedProvider.overrideWithValue(isAndroidTv),
      tvModeStoreProvider.overrideWithValue(tvModePreferences),
      appPreferencesProvider.overrideWithValue(preferences),
      autoCheckUpdateEnabledProvider.overrideWithValue(true),
    ],
    child: MusicApp(startupNotice: startupNotice),
  );
}
