import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/app_update.dart';
import '../models/music.dart';

/// 公开更新仓库配置（GitHub Releases / Raw + 国内 gh-proxy 加速回退）。
const updateRepoOwner = 'jypleo';
const updateRepoName = 'future_music';
const updateProxyPrefix = 'https://gh-proxy.com/';
const updateReleasePageUrl =
    'https://github.com/$updateRepoOwner/$updateRepoName/releases/latest';

/// 编译期默认版本兜底（当平台原生通道不可用时使用，应与 pubspec.yaml 保持一致）。
const fallbackAppVersion = '1.1.5';
const fallbackAppBuildNumber = 22;

const _updateChannel = MethodChannel('futuremusic/app_update');
const _ignoredBuildKey = 'update.ignoredBuild';

/// 构造候选下载地址列表：优先走 `https://gh-proxy.com/` 国内加速，失败回退 GitHub 直连。
List<String> buildAcceleratedUrls(String rawUrl) {
  final trimmed = rawUrl.trim();
  if (trimmed.isEmpty) return const [];
  if (trimmed.startsWith(updateProxyPrefix)) return [trimmed];
  if (trimmed.startsWith('https://github.com/') ||
      trimmed.startsWith('https://raw.githubusercontent.com/')) {
    return ['$updateProxyPrefix$trimmed', trimmed];
  }
  return [trimmed];
}

/// 公开更新清单拉取候选地址（兼容仓库根目录 `latest.json` 与 Release Assets）。
const List<String> defaultUpdateManifestUrls = [
  '${updateProxyPrefix}https://raw.githubusercontent.com/$updateRepoOwner/$updateRepoName/main/latest.json',
  '${updateProxyPrefix}https://github.com/$updateRepoOwner/$updateRepoName/releases/latest/download/latest.json',
  'https://raw.githubusercontent.com/$updateRepoOwner/$updateRepoName/main/latest.json',
  'https://github.com/$updateRepoOwner/$updateRepoName/releases/latest/download/latest.json',
];

/// 检查结果。
class UpdateCheckResult {
  const UpdateCheckResult({
    required this.current,
    required this.remote,
    required this.hasUpdate,
    this.asset,
  });

  final AppVersionInfo current;
  final AppUpdateInfo remote;
  final bool hasUpdate;
  final ReleaseAsset? asset;
}

/// 自动更新服务：负责多源拉取清单、版本比较、Android APK 下载与 SHA-256 校验、原生安装/跳转。
class AppUpdateService {
  AppUpdateService({
    Dio? dio,
    this.preferences,
    List<String>? manifestUrls,
    Future<Directory> Function()? tempDirectoryProvider,
    this.versionLoader,
  }) : _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 8),
               sendTimeout: const Duration(seconds: 8),
               receiveTimeout: const Duration(seconds: 15),
             ),
           ),
       _manifestUrls = manifestUrls ?? defaultUpdateManifestUrls,
       _tempDirectoryProvider = tempDirectoryProvider ?? getTemporaryDirectory;

  final Dio _dio;
  final SharedPreferences? preferences;
  final List<String> _manifestUrls;
  final Future<Directory> Function() _tempDirectoryProvider;
  final Future<AppVersionInfo> Function()? versionLoader;

  /// 读取当前安装包版本与设备 ABI。
  Future<AppVersionInfo> currentVersion() async {
    if (versionLoader != null) return versionLoader!();
    try {
      final raw = await _updateChannel.invokeMapMethod<String, dynamic>(
        'getVersion',
      );
      if (raw != null) {
        final ver = (raw['version']?.toString() ?? '').trim();
        final build =
            (raw['buildNumber'] as num?)?.toInt() ??
            int.tryParse(raw['buildNumber']?.toString() ?? '') ??
            fallbackAppBuildNumber;
        final abis = (raw['supportedAbis'] is List)
            ? (raw['supportedAbis'] as List)
                  .map((e) => e.toString())
                  .where((e) => e.isNotEmpty)
                  .toList()
            : const <String>[];
        if (ver.isNotEmpty) {
          return AppVersionInfo(
            version: ver,
            buildNumber: build,
            supportedAbis: abis,
          );
        }
      }
    } catch (_) {
      // 测试环境或通道未注册时回退编译期常量。
    }
    return const AppVersionInfo(
      version: fallbackAppVersion,
      buildNumber: fallbackAppBuildNumber,
    );
  }

  /// 为当前运行平台与设备架构挑选最匹配的安装包资产。
  ReleaseAsset? selectAsset(
    AppUpdateInfo info,
    AppVersionInfo current, {
    required bool tvMode,
    TargetPlatform? platformOverride,
  }) {
    final target = platformOverride ?? defaultTargetPlatform;
    final p = info.platforms;
    return switch (target) {
      TargetPlatform.android =>
        (tvMode || (current.supportedAbis.isNotEmpty && !current.prefersArm64))
            ? (p['android_tv_v7a'] ?? p['android_arm64'] ?? p['android'])
            : (p['android_arm64'] ?? p['android_tv_v7a'] ?? p['android']),
      TargetPlatform.iOS => p['ios'],
      TargetPlatform.macOS => p['macos'],
      TargetPlatform.windows => p['windows'],
      _ => null,
    };
  }

  /// 检查远端更新：按顺序尝试加速源与 GitHub 直连。
  Future<UpdateCheckResult> checkForUpdate({
    required bool tvMode,
    bool ignoreSkipped = true,
    TargetPlatform? platformOverride,
  }) async {
    final current = await currentVersion();
    AppUpdateInfo? remote;
    Object? lastError;

    for (final url in _manifestUrls) {
      try {
        final resp = await _dio.get<dynamic>(
          url,
          options: Options(
            responseType: ResponseType.plain,
            headers: const {
              'Accept': 'application/json',
              'Cache-Control': 'no-cache',
            },
            validateStatus: (_) => true,
          ),
        );
        if ((resp.statusCode ?? 0) >= 200 && (resp.statusCode ?? 0) < 300) {
          final text = (resp.data?.toString() ?? '').trim();
          if (text.isNotEmpty) {
            final parsed = AppUpdateInfo.fromJson(jsonDecode(text));
            if (parsed != null) {
              remote = parsed;
              break;
            }
          }
        }
      } catch (error) {
        lastError = error;
      }
    }

    if (remote == null) {
      if (lastError is MusicFailure) throw lastError;
      throw const MusicFailure('检查更新失败，请检查网络连接后重试');
    }

    final newer = isNewerUpdate(current, remote);
    final ignoredBuild = preferences?.getInt(_ignoredBuildKey);
    final suppressed =
        !ignoreSkipped &&
        !remote.force &&
        ignoredBuild != null &&
        ignoredBuild >= remote.buildNumber;

    return UpdateCheckResult(
      current: current,
      remote: remote,
      hasUpdate: newer && !suppressed,
      asset: selectAsset(
        remote,
        current,
        tvMode: tvMode,
        platformOverride: platformOverride,
      ),
    );
  }

  Future<void> ignoreBuild(int buildNumber) async {
    await preferences?.setInt(_ignoredBuildKey, buildNumber);
  }

  /// 下载安装包到临时目录并执行 SHA-256 完整性校验（优先 gh-proxy 加速，失败回退直连）。
  Future<File> downloadAndVerify(
    ReleaseAsset asset, {
    required String version,
    void Function(int received, int total)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final root = await _tempDirectoryProvider();
    final dir = Directory('${root.path}/app_updates');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final safeVer = version.replaceAll(RegExp(r'[^0-9A-Za-z._-]'), '_');
    final target = File('${dir.path}/FutureMusic-$safeVer.apk');
    final tmp = File('${target.path}.part');

    final urls = buildAcceleratedUrls(asset.url);
    Object? lastError;
    var downloaded = false;

    for (final url in urls) {
      if (cancelToken?.isCancelled == true) {
        throw const MusicFailure('已取消下载');
      }
      try {
        if (await tmp.exists()) await tmp.delete();
        await _dio.download(
          url,
          tmp.path,
          cancelToken: cancelToken,
          onReceiveProgress: (received, total) {
            final expectedTotal = total > 0 ? total : asset.size;
            onProgress?.call(received, expectedTotal);
          },
          options: Options(
            receiveTimeout: const Duration(minutes: 5),
            followRedirects: true,
          ),
        );
        downloaded = true;
        break;
      } on DioException catch (e) {
        if (CancelToken.isCancel(e)) {
          if (await tmp.exists()) await tmp.delete();
          throw const MusicFailure('已取消下载');
        }
        lastError = e;
      } catch (e) {
        lastError = e;
      }
    }

    if (!downloaded || !await tmp.exists()) {
      if (lastError is MusicFailure) throw lastError;
      throw const MusicFailure('安装包下载失败，请检查网络后重试');
    }

    // 若清单包含 SHA-256，必须严格校验文件完整性，防止安装损坏或被篡改的 APK。
    if (asset.sha256.isNotEmpty) {
      final digest = (await sha256.bind(tmp.openRead()).first).toString();
      if (digest.toLowerCase() != asset.sha256.toLowerCase()) {
        await tmp.delete();
        throw const MusicFailure('安装包校验失败（SHA-256 不匹配），已终止安装');
      }
    }

    if (await target.exists()) await target.delete();
    await tmp.rename(target.path);
    return target;
  }

  /// 调用 Android 原生 FileProvider 安装器安装本地 APK。
  Future<bool> installAndroidApk(File apkFile) async {
    try {
      return await _updateChannel.invokeMethod<bool>('installApk', {
            'path': apkFile.path,
          }) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 调用系统浏览器打开下载链接或 Release 页面（仅放行本仓库与 gh-proxy 白名单）。
  Future<bool> openExternalDownload(String url) async {
    try {
      return await _updateChannel.invokeMethod<bool>('openUrl', {
            'url': url.trim(),
          }) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
