import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme.dart';
import '../../app/tv_mode_controller.dart';
import '../../core/models/app_update.dart';
import '../../core/network/app_update_service.dart';
import '../../core/widgets/music_widgets.dart';

/// 应用级 `SharedPreferences` 注入点（由 `main.dart` 提供，供更新偏好等轻量模块复用）。
final appPreferencesProvider = Provider<SharedPreferences?>((ref) => null);

/// 是否启用启动时静默检查更新（默认仅在正式入口 `main.dart` 开启，避免单元测试产生定时网络请求）。
final autoCheckUpdateEnabledProvider = Provider<bool>((ref) => false);

final appUpdateServiceProvider = Provider<AppUpdateService>((ref) {
  final prefs = ref.watch(appPreferencesProvider);
  return AppUpdateService(preferences: prefs);
});

final currentAppVersionProvider = FutureProvider<AppVersionInfo>(
  (ref) => ref.watch(appUpdateServiceProvider).currentVersion(),
  retry: (_, _) => null,
);

/// “我的”页「检查更新」设置卡片。
class UpdateSetting extends ConsumerStatefulWidget {
  const UpdateSetting({super.key});

  @override
  ConsumerState<UpdateSetting> createState() => _UpdateSettingState();
}

class _UpdateSettingState extends ConsumerState<UpdateSetting> {
  bool _checking = false;

  Future<void> _check() async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      final service = ref.read(appUpdateServiceProvider);
      final tvMode = ref.read(isTvModeProvider);
      final result = await service.checkForUpdate(
        tvMode: tvMode,
        ignoreSkipped: true,
      );
      if (!mounted) return;
      if (!result.hasUpdate) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('当前已是最新版本（v${result.current.version}）')),
        );
        return;
      }
      await showDialog<void>(
        context: context,
        barrierDismissible: !result.remote.force,
        builder: (_) => AppUpdateDialog(service: service, result: result),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(failureText(error))));
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final version = ref.watch(currentAppVersionProvider).value;
    final subtitle = version == null
        ? '当前版本 v$fallbackAppVersion'
        : '当前版本 ${version.display}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: Material(
        color: context.musicColors.surface,
        borderRadius: BorderRadius.circular(18),
        child: ListTile(
          key: const ValueKey('app-update-check'),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 18,
            vertical: 4,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          leading: Icon(
            Icons.system_update_rounded,
            color: context.musicColors.accent,
          ),
          title: const Text('检查更新'),
          subtitle: Text(subtitle),
          trailing: _checking
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.chevron_right),
          onTap: _checking ? null : _check,
        ),
      ),
    );
  }
}

/// 发现新版本弹窗：Android / Android TV 应用内下载直装，iOS / 桌面端跳转下载。
class AppUpdateDialog extends StatefulWidget {
  const AppUpdateDialog({
    super.key,
    required this.service,
    required this.result,
    this.platformOverride,
  });

  final AppUpdateService service;
  final UpdateCheckResult result;
  final TargetPlatform? platformOverride;

  @override
  State<AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<AppUpdateDialog> {
  bool _downloading = false;
  bool _installing = false;
  int _received = 0;
  int _total = 0;
  String? _error;
  CancelToken? _cancelToken;

  TargetPlatform get _platform =>
      widget.platformOverride ?? defaultTargetPlatform;
  bool get _isAndroid => _platform == TargetPlatform.android;
  bool get _isIos => _platform == TargetPlatform.iOS;

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
  }

  Future<void> _startAndroidUpdate() async {
    final asset = widget.result.asset;
    if (asset == null) {
      await _openBrowserDownload();
      return;
    }
    if (_downloading || _installing) return;
    final token = CancelToken();
    setState(() {
      _downloading = true;
      _installing = false;
      _received = 0;
      _total = asset.size;
      _error = null;
      _cancelToken = token;
    });
    try {
      final apk = await widget.service.downloadAndVerify(
        asset,
        version: widget.result.remote.version,
        cancelToken: token,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _received = received;
            _total = total;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _installing = true;
      });
      final launched = await widget.service.installAndroidApk(apk);
      if (!mounted) return;
      setState(() => _installing = false);
      if (launched) {
        Navigator.of(context).pop();
      } else {
        setState(() {
          _error = '无法拉起系统安装器，请检查“允许安装未知应用”权限或改用浏览器下载';
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _downloading = false;
        _installing = false;
        _error = failureText(error);
      });
    }
  }

  Future<void> _openBrowserDownload() async {
    final asset = widget.result.asset;
    final rawUrl = asset != null
        ? buildAcceleratedUrls(asset.url).first
        : (widget.result.remote.releaseUrl.isNotEmpty
              ? widget.result.remote.releaseUrl
              : updateReleasePageUrl);
    final opened = await widget.service.openExternalDownload(rawUrl);
    if (!mounted) return;
    if (opened) {
      if (!widget.result.remote.force) {
        Navigator.of(context).pop();
      }
    } else {
      setState(() => _error = '无法打开浏览器，请手动访问 GitHub Releases 下载');
    }
  }

  @override
  Widget build(BuildContext context) {
    final remote = widget.result.remote;
    final current = widget.result.current;
    final asset = widget.result.asset;
    final progress = _total > 0 ? (_received / _total).clamp(0.0, 1.0) : null;

    return PopScope(
      canPop: !remote.force && !_downloading,
      child: AlertDialog(
        key: const ValueKey('app-update-dialog'),
        title: Row(
          children: [
            Icon(Icons.new_releases_rounded, color: context.musicColors.accent),
            const SizedBox(width: 8),
            Expanded(child: Text('发现新版本 v${remote.version}')),
          ],
        ),
        content: SizedBox(
          width: 340,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '当前 v${current.version} → 最新 v${remote.version}'
                  '${asset != null && asset.size > 0 ? ' · ${_formatSize(asset.size)}' : ''}',
                  style: TextStyle(
                    fontSize: 12,
                    color: context.musicColors.muted,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  remote.changelog.isEmpty ? '包含功能优化与问题修复。' : remote.changelog,
                  style: const TextStyle(height: 1.55),
                ),
                if (_isIos) ...[
                  const SizedBox(height: 12),
                  Text(
                    '提示：iOS 端将跳转浏览器下载最新未签名 IPA，下载后请使用您自己的签名工具安装。',
                    style: TextStyle(
                      fontSize: 12,
                      color: context.musicColors.muted,
                    ),
                  ),
                ],
                if (_downloading || _installing) ...[
                  const SizedBox(height: 16),
                  LinearProgressIndicator(value: _installing ? null : progress),
                  const SizedBox(height: 8),
                  Text(
                    _installing
                        ? '校验通过，正在调起系统安装器…'
                        : _total > 0
                        ? '正在下载 ${_formatSize(_received)} / ${_formatSize(_total)} '
                              '(${((progress ?? 0) * 100).toStringAsFixed(0)}%)'
                        : '正在下载 ${_formatSize(_received)}…',
                    style: TextStyle(
                      fontSize: 12,
                      color: context.musicColors.muted,
                    ),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          if (_downloading)
            TextButton(
              key: const ValueKey('app-update-cancel-download'),
              onPressed: () => _cancelToken?.cancel(),
              child: const Text('取消下载'),
            )
          else ...[
            if (!remote.force) ...[
              TextButton(
                key: const ValueKey('app-update-ignore'),
                onPressed: () async {
                  await widget.service.ignoreBuild(remote.buildNumber);
                  if (context.mounted) Navigator.of(context).pop();
                },
                child: const Text('忽略此版本'),
              ),
              TextButton(
                key: const ValueKey('app-update-later'),
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('稍后再说'),
              ),
            ],
            if (_isAndroid && _error != null)
              TextButton(
                key: const ValueKey('app-update-browser-fallback'),
                onPressed: _openBrowserDownload,
                child: const Text('浏览器下载'),
              ),
            FilledButton(
              key: const ValueKey('app-update-action'),
              autofocus: true,
              onPressed: _installing
                  ? null
                  : (_isAndroid ? _startAndroidUpdate : _openBrowserDownload),
              child: Text(_isAndroid ? '立即更新' : '前往下载'),
            ),
          ],
        ],
      ),
    );
  }
}

/// 启动静默检查更新包装组件（延迟 3 秒检查，避免拖慢冷启动首帧）。
class AutoUpdateGate extends ConsumerStatefulWidget {
  const AutoUpdateGate({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<AutoUpdateGate> createState() => _AutoUpdateGateState();
}

class _AutoUpdateGateState extends ConsumerState<AutoUpdateGate> {
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scheduled || !mounted) return;
      if (!ref.read(autoCheckUpdateEnabledProvider)) return;
      _scheduled = true;
      unawaited(_silentCheck());
    });
  }

  Future<void> _silentCheck() async {
    await Future<void>.delayed(const Duration(seconds: 3));
    if (!mounted) return;
    try {
      final service = ref.read(appUpdateServiceProvider);
      final tvMode = ref.read(isTvModeProvider);
      final result = await service.checkForUpdate(
        tvMode: tvMode,
        ignoreSkipped: false,
      );
      if (!mounted || !result.hasUpdate) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: !result.remote.force,
        builder: (_) => AppUpdateDialog(service: service, result: result),
      );
    } catch (_) {
      // 静默检查失败不打扰用户。
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

String _formatSize(int bytes) {
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  if (bytes >= 1024) {
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }
  return '$bytes B';
}
