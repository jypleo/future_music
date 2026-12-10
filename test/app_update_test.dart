import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mygo_music_mobile/core/models/app_update.dart';
import 'package:mygo_music_mobile/core/models/music.dart';
import 'package:mygo_music_mobile/core/network/app_update_service.dart';
import 'package:mygo_music_mobile/features/library/update_setting.dart';

class _FakeHttpAdapter implements HttpClientAdapter {
  _FakeHttpAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);

  @override
  void close({bool force = false}) {}
}

class _FakeDialogUpdateService extends AppUpdateService {
  _FakeDialogUpdateService({super.preferences});

  final List<String> installedPaths = [];
  final List<String> openedUrls = [];

  @override
  Future<File> downloadAndVerify(
    ReleaseAsset asset, {
    required String version,
    CancelToken? cancelToken,
    void Function(int received, int total)? onProgress,
  }) async {
    onProgress?.call(asset.size, asset.size);
    return File('/tmp/FutureMusic-$version.apk');
  }

  @override
  Future<bool> installAndroidApk(File apkFile) async {
    installedPaths.add(apkFile.path);
    return true;
  }

  @override
  Future<bool> openExternalDownload(String url) async {
    openedUrls.add(url);
    return true;
  }
}

Map<String, Object?> _sampleManifest({
  String version = '1.2.0',
  int buildNumber = 25,
  bool force = false,
  String apkSha256 = '',
  int apkSize = 1024,
}) => {
  'version': version,
  'buildNumber': buildNumber,
  'publishedAt': '2026-12-10T06:00:00Z',
  'force': force,
  'changelog': '1. 新增自动更新\n2. 修复播放问题',
  'releaseUrl': 'https://github.com/jypleo/future_music/releases/tag/v$version',
  'platforms': {
    'android_arm64': {
      'url':
          'https://github.com/jypleo/future_music/releases/download/v$version/FutureMusic-$version-$buildNumber-arm64-v8a.apk',
      'sha256': apkSha256,
      'size': apkSize,
    },
    'android_tv_v7a': {
      'url':
          'https://github.com/jypleo/future_music/releases/download/v$version/FutureMusic-$version-$buildNumber-tv-armeabi-v7a.apk',
      'sha256': apkSha256,
      'size': apkSize,
    },
    'ios': {
      'url':
          'https://github.com/jypleo/future_music/releases/download/v$version/FutureMusic-$version-$buildNumber-unsigned.ipa',
      'sha256': 'abc',
      'size': 2048,
    },
    'macos': {
      'url':
          'https://github.com/jypleo/future_music/releases/download/v$version/FutureMusic-$version-$buildNumber-macos.zip',
      'sha256': 'def',
      'size': 4096,
    },
    'windows': {
      'url':
          'https://github.com/jypleo/future_music/releases/download/v$version/FutureMusic-$version-$buildNumber-windows-x64.zip',
      'sha256': 'ghi',
      'size': 4096,
    },
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // 验证语义化版本号与 buildNumber 比较规则及更新判定。
  test('compareSemver 与 isNewerUpdate 正确判断新旧版本', () {
    expect(compareSemver('1.1.4', '1.1.3'), greaterThan(0));
    expect(compareSemver('v1.2.0', '1.1.9'), greaterThan(0));
    expect(compareSemver('1.1.3', '1.1.3'), 0);
    expect(compareSemver('1.1.2', '1.1.3'), lessThan(0));

    const current = AppVersionInfo(version: '1.1.3', buildNumber: 20);
    expect(
      isNewerUpdate(
        current,
        AppUpdateInfo.fromJson(
          _sampleManifest(version: '1.1.4', buildNumber: 20),
        )!,
      ),
      isTrue,
    );
    expect(
      isNewerUpdate(
        current,
        AppUpdateInfo.fromJson(
          _sampleManifest(version: '1.1.3', buildNumber: 21),
        )!,
      ),
      isTrue,
    );
    expect(
      isNewerUpdate(
        current,
        AppUpdateInfo.fromJson(
          _sampleManifest(version: '1.1.3', buildNumber: 20),
        )!,
      ),
      isFalse,
    );
    expect(
      isNewerUpdate(
        current,
        AppUpdateInfo.fromJson(
          _sampleManifest(version: '1.1.2', buildNumber: 99),
        )!,
      ),
      isFalse,
    );
  });

  // 验证国内 gh-proxy.com 加速优先与 GitHub 直连回退顺序。
  test('buildAcceleratedUrls 优先生成 gh-proxy.com 加速链接并保留直连回退', () {
    const raw =
        'https://github.com/jypleo/future_music/releases/download/v1.2.0/app.apk';
    expect(buildAcceleratedUrls(raw), ['https://gh-proxy.com/$raw', raw]);
    expect(buildAcceleratedUrls('https://gh-proxy.com/$raw'), [
      'https://gh-proxy.com/$raw',
    ]);
  });

  // 验证各平台与 Android ABI / TV 模式的安装包匹配逻辑。
  test('selectAsset 正确区分 Android arm64、TV v7a、32 位设备及 iOS/桌面端', () {
    final service = AppUpdateService();
    final info = AppUpdateInfo.fromJson(_sampleManifest())!;

    final phoneArm64 = service.selectAsset(
      info,
      const AppVersionInfo(
        version: '1.1.3',
        buildNumber: 20,
        supportedAbis: ['arm64-v8a', 'armeabi-v7a'],
      ),
      tvMode: false,
      platformOverride: TargetPlatform.android,
    );
    expect(phoneArm64?.url, contains('arm64-v8a.apk'));

    final tvAsset = service.selectAsset(
      info,
      const AppVersionInfo(
        version: '1.1.3',
        buildNumber: 20,
        supportedAbis: ['arm64-v8a', 'armeabi-v7a'],
      ),
      tvMode: true,
      platformOverride: TargetPlatform.android,
    );
    expect(tvAsset?.url, contains('tv-armeabi-v7a.apk'));

    final legacy32Bit = service.selectAsset(
      info,
      const AppVersionInfo(
        version: '1.1.3',
        buildNumber: 20,
        supportedAbis: ['armeabi-v7a'],
      ),
      tvMode: false,
      platformOverride: TargetPlatform.android,
    );
    expect(legacy32Bit?.url, contains('tv-armeabi-v7a.apk'));

    expect(
      service
          .selectAsset(
            info,
            const AppVersionInfo(version: '1.1.3', buildNumber: 20),
            tvMode: false,
            platformOverride: TargetPlatform.iOS,
          )
          ?.url,
      contains('unsigned.ipa'),
    );
    expect(
      service
          .selectAsset(
            info,
            const AppVersionInfo(version: '1.1.3', buildNumber: 20),
            tvMode: false,
            platformOverride: TargetPlatform.macOS,
          )
          ?.url,
      contains('macos.zip'),
    );
    expect(
      service
          .selectAsset(
            info,
            const AppVersionInfo(version: '1.1.3', buildNumber: 20),
            tvMode: false,
            platformOverride: TargetPlatform.windows,
          )
          ?.url,
      contains('windows-x64.zip'),
    );
  });

  // 验证多源拉取回退与忽略版本偏好行为。
  test('checkForUpdate 首源失败时自动回退且支持忽略指定 buildNumber', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final requested = <String>[];

    final dio = Dio();
    dio.httpClientAdapter = _FakeHttpAdapter((options) async {
      requested.add(options.uri.toString());
      if (requested.length == 1) {
        throw DioException(requestOptions: options, message: 'proxy timeout');
      }
      return ResponseBody.fromString(
        jsonEncode(_sampleManifest(version: '1.2.0', buildNumber: 25)),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    });

    final service = AppUpdateService(
      dio: dio,
      preferences: prefs,
      manifestUrls: const [
        'https://gh-proxy.com/https://raw.githubusercontent.com/jypleo/future_music/main/latest.json',
        'https://raw.githubusercontent.com/jypleo/future_music/main/latest.json',
      ],
      versionLoader: () async =>
          const AppVersionInfo(version: '1.1.3', buildNumber: 20),
    );

    final first = await service.checkForUpdate(
      tvMode: false,
      ignoreSkipped: false,
      platformOverride: TargetPlatform.android,
    );
    expect(requested.length, 2);
    expect(first.hasUpdate, isTrue);
    expect(first.remote.version, '1.2.0');

    // 忽略 build 25 后，静默检查不再提示，但手动检查仍可提示。
    await service.ignoreBuild(25);
    final silent = await service.checkForUpdate(
      tvMode: false,
      ignoreSkipped: false,
      platformOverride: TargetPlatform.android,
    );
    expect(silent.hasUpdate, isFalse);

    final manual = await service.checkForUpdate(
      tvMode: false,
      ignoreSkipped: true,
      platformOverride: TargetPlatform.android,
    );
    expect(manual.hasUpdate, isTrue);
  });

  // 验证 APK 下载后的 SHA-256 严格校验：匹配时成功落盘，不匹配时清理并报错。
  test('downloadAndVerify 校验 SHA-256 通过落盘、失败清理临时文件', () async {
    final tempDir = await Directory.systemTemp.createTemp('future_update_test');
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    final apkBytes = Uint8List.fromList(utf8.encode('fake-apk-binary-payload'));
    final validSha = sha256.convert(apkBytes).toString();
    final requested = <String>[];

    final dio = Dio();
    dio.httpClientAdapter = _FakeHttpAdapter((options) async {
      requested.add(options.uri.toString());
      // 模拟加速源失败、直连成功。
      if (options.uri.toString().startsWith(updateProxyPrefix)) {
        throw DioException(requestOptions: options, message: 'proxy 502');
      }
      return ResponseBody.fromBytes(
        apkBytes,
        200,
        headers: {
          Headers.contentLengthHeader: ['${apkBytes.length}'],
        },
      );
    });

    final service = AppUpdateService(
      dio: dio,
      tempDirectoryProvider: () async => tempDir,
    );

    const url =
        'https://github.com/jypleo/future_music/releases/download/v1.2.0/app.apk';
    final downloaded = await service.downloadAndVerify(
      ReleaseAsset(url: url, sha256: validSha, size: apkBytes.length),
      version: '1.2.0',
    );
    expect(await downloaded.exists(), isTrue);
    expect(await downloaded.readAsBytes(), apkBytes);
    expect(requested.first, startsWith(updateProxyPrefix));
    expect(requested.last, url);

    // SHA-256 不匹配必须失败且不残留伪造文件。
    await expectLater(
      service.downloadAndVerify(
        ReleaseAsset(url: url, sha256: '0' * 64, size: apkBytes.length),
        version: '1.2.1',
      ),
      throwsA(isA<MusicFailure>()),
    );
    final badFile = File('${tempDir.path}/app_updates/FutureMusic-1.2.1.apk');
    expect(await badFile.exists(), isFalse);
  });

  // 验证 Android 更新弹窗应用内下载并拉起安装器，iOS 弹窗跳转外部下载，以及忽略版本按钮。
  testWidgets('AppUpdateDialog 按平台展示对应操作并触发原生通道', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final service = _FakeDialogUpdateService(preferences: prefs);
    final remote = AppUpdateInfo.fromJson(
      _sampleManifest(apkSha256: 'a' * 64, apkSize: 1024),
    )!;
    const current = AppVersionInfo(version: '1.1.3', buildNumber: 20);

    // 1) Android 场景：点击「立即更新」后下载并调用 installAndroidApk。
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => AppUpdateDialog(
                  service: service,
                  result: UpdateCheckResult(
                    current: current,
                    remote: remote,
                    hasUpdate: true,
                    asset: remote.platforms['android_arm64'],
                  ),
                  platformOverride: TargetPlatform.android,
                ),
              ),
              child: const Text('open-android'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open-android'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('app-update-action')), findsOneWidget);
    expect(find.text('立即更新'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('app-update-action')));
    await tester.pumpAndSettle();
    expect(service.installedPaths, isNotEmpty);

    // 2) iOS 场景：展示自签提示与「前往下载」，点击调用 openExternalDownload。
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => AppUpdateDialog(
                  service: service,
                  result: UpdateCheckResult(
                    current: current,
                    remote: remote,
                    hasUpdate: true,
                    asset: remote.platforms['ios'],
                  ),
                  platformOverride: TargetPlatform.iOS,
                ),
              ),
              child: const Text('open-ios'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open-ios'));
    await tester.pumpAndSettle();
    expect(find.text('前往下载'), findsOneWidget);
    expect(find.textContaining('未签名 IPA'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('app-update-action')));
    await tester.pumpAndSettle();
    expect(
      service.openedUrls.single,
      startsWith('https://gh-proxy.com/https://github.com/jypleo/future_music'),
    );

    // 3) 忽略此版本写入偏好。
    await tester.tap(find.text('open-ios'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('app-update-ignore')));
    await tester.pumpAndSettle();
    expect(prefs.getInt('update.ignoredBuild'), 25);
  });
}
