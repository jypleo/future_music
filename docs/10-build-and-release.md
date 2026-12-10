# 构建与分发

## 桌面 Flutter 客户端

2026-11-12 新增 macOS 与 Windows 工程，复用当前 Flutter 客户端的 QQ / 网易云接口、登录与音乐源管理，项目现为根目录 Flutter 工程。当前 SDK 为 Flutter 3.47.9 / Dart 3.13.7，按 `pubspec.lock` 获取依赖。

macOS 最低 12.0，在装有 Xcode 的 Mac 上执行：

```bash
flutter pub get --enforce-lockfile
flutter run -d macos
bash scripts/build_macos.sh
```

脚本输出 `build/releases/FutureMusic-1.0.0-10-macos.zip` 和 SHA-256。ZIP 内为完整 `.app`，可解压后移到“应用程序”。当前是本地 ad-hoc 签名，未配置 Developer ID 签名和 Apple 公证，下载分发的机器可能需要在系统“隐私与安全性”中由使用者确认打开。Release bundle ID 为 `com.futuremusic`，Debug / Profile 为 `dev.wyny.futuremusic.desktop`，两者本地账号和设置独立。

Windows 使用 Windows 10 1809+ / 11 x64、Visual Studio 2022 的“使用 C++ 的桌面开发”工作负载及 Windows SDK。在 PowerShell 执行：

```powershell
flutter pub get --enforce-lockfile
flutter run -d windows
./scripts/build_windows.ps1
```

脚本输出 `build/releases/FutureMusic-1.0.0-10-windows-x64.zip`；必须完整解压后运行 `FutureMusic.exe`，保留相邻 DLL 与 `data/`。必要时安装 Microsoft Visual C++ 2015–2022 x64 运行库。当前未配置发行签名或安装向导。

仓库提交至 GitHub 后可手动触发 `FutureMusic Flutter desktop` 工作流，在 macOS 和 Windows runner 分别分析、测试、构建并保存 ZIP artifact；不会创建发行版。该工作流本轮仅写入，未触发。

窗口宽度 800 起显示侧栏，1200 起展开；1000 起完整播放器并排显示唱片与歌词。空格播放/暂停，左右方向键前后 5 秒，Cmd/Ctrl + 左右方向键切歌，Esc 返回。文本框和弹层拥有键盘操作优先权。

可选原生插件冒烟检查（使用静音 WAV、一次性 Keychain 项，不访问账号或网络）：

```bash
flutter run -d macos -t tool/desktop_native_smoke.dart
# Windows 改为 -d windows。结束后正常运行不要保留 -t 参数。
```

平台验证与实际产物见 [迭代 28](iterations/28-adaptive-desktop.md)。Windows 原生运行、系统媒体键和真实账号登录待对应系统验收。

## 1. 当前状态

核对日期：2026-11-09。Flutter Android/iOS 工程和锁定依赖已创建。iOS debug 签名包已构建、安装到 USB iPhone，并连接 Flutter 调试；真实播放与短时锁屏续播已有实测证据。Android debug APK 已通过应用模块构建和 apksigner 签名验证，产物为 `build/app/outputs/flutter-apk/app-debug.apk`；尚无 Android 设备实测。最新音质和歌词交互包已重新构建并安装 iPhone，证据见 [迭代 03](iterations/03-quality-and-lyrics.md)；发现页与连续播放修复见 [迭代 02](iterations/02-discovery-parity.md)；基础配置见 [迭代 01](iterations/01-foundation.md)。

2026-11-09 队列管理与个人音乐库版本已重新通过 iOS 签名 debug 构建、Android 应用模块 debug 构建和 APK 签名校验。iPhone 已重新连接并完成安装、部分个人库/队列验收；新增真机验收项见 [迭代 07](iterations/07-queue-management.md) 和 [迭代 08](iterations/08-personal-library.md)。

当前应用版本为 `1.0.0+2`，属于开发版本；尚未提供正式发布签名或商店分发。

2026-11-11 已将包含 QQ 模式的 **1.0.0 (3) AOT Profile** 开发版本覆盖安装至 iPhone Air（iOS 27.2.1）。构建命令为 `flutter --no-version-check build ios --profile --build-number=3`，沿用开发包名与自动签名；设备端无调试器启动及再次启动通过，可从桌面独立运行。此构建号为命令覆盖，`pubspec.yaml` 未修改；详细边界见 [迭代 21](iterations/21-qq-music-mode.md)。需要断开电脑使用时采用 AOT Profile 或已签名 Release；iOS Debug 不用于验收脱离调试器启动。

2026-11-12 已将 QQ 授权修复版 **1.0.0 (4) AOT Profile** 覆盖安装至同一 iPhone，签名和无调试器启动通过，用户确认重新扫码后登录成功。命令为 `flutter --no-version-check build ios --profile --build-number=4`，包名与应用数据延续；记录见 [迭代 22](iterations/22-qq-oauth-cookies.md)。Android 本轮未构建或安装。

## 2. 本地开发

在项目根目录执行：

```bash
export PUB_HOSTED_URL=https://pub.flutter-io.cn
export FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn
flutter pub get
flutter analyze
flutter test
flutter devices
flutter run -d <device-id>
```

当前使用 Flutter 3.47.9 / Dart 3.13.7。不要再次对已有工程执行初始化覆盖文档、原生配置或测试。应用 `pubspec.lock` 用于固定解析版本，升级依赖时单独验证。

## 3. Android

Debug / Profile 的 applicationId 为 `dev.wyny.mygo_music_mobile`，Release 为 `com.futuremusic`；namespace 保持 `dev.wyny.mygo_music_mobile`。JDK 使用 Android Studio bundled JDK 21.0.7；直接运行 Gradle 时应显式选择同一 JDK，避免落到 shell 的 Corretto 18。

```bash
flutter build apk --debug
flutter run -d <android-device-id>
```

Gradle wrapper 为 9.3.1 bin，配置了官方 SHA-256 校验值。原来的 all 下载缓存损坏问题已修复。若此机器再次在 Maven Central / Google Maven 下载停滞，可在 `android/` 使用已验证恢复下载的单次参数，不修改全局代理：

```bash
JAVA_HOME='/Applications/Android Studio.app/Contents/jbr/Contents/Home' \
PUB_HOSTED_URL=https://pub.flutter-io.cn \
FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn \
./gradlew :app:assembleDebug --max-workers=4 \
  '-Dhttp.nonProxyHosts=localhost|127.*|repo.maven.apache.org|dl.google.com|storage.flutter-io.cn' \
  '-Dhttps.nonProxyHosts=localhost|127.*|repo.maven.apache.org|dl.google.com|storage.flutter-io.cn'
```

本机已补齐 Flutter 所需 NDK 28.2.13676358 与 Build-Tools 36.0.0；首次构建会自动获取缺少的工具。当前 APK 最低 Android API 24，目标 API 36，包含 arm64-v8a、armeabi-v7a 和 x86_64。本机尚无 Android 手机或启动中的模拟器，后台服务、媒体通知与音频焦点只能标记配置完成、真机未验证。

确认 debug 包与真实设备通过后，再进行 release 构建：

```bash
flutter build apk --release
flutter build appbundle --release
```

仅打包 ARM64（arm64-v8a）的可安装 APK：

```bash
JAVA_HOME='/Applications/Android Studio.app/Contents/jbr/Contents/Home' \
PUB_HOSTED_URL=https://pub.flutter-io.cn \
FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn \
flutter --no-version-check build apk --release --target-platform android-arm64 --split-per-abi
```

输出为 `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`，交付副本按版本命名为 `FutureMusic-<版本>-<构建号>-arm64-v8a.apk`。`--split-per-abi` 同时排除依赖插件附带的其他架构原生库，不能仅靠 `--target-platform` 判断 APK 内只有 v8。发行包和开发包可并存，数据与登录分别保存。

当前模板的 release 仍引用 debug signingConfig，必须先配置自己的发布 keystore，才能将产物作为正式版本分发。签名密钥不入库。直装使用 APK，商店通常使用 AAB。在线音乐不默认申请全部媒体文件或相机权限。

## 4. iOS

显示名为 `FutureMusic`，最低 iOS 15.0。Debug / Profile 的 bundle ID 为 `dev.wyny.mygoMusicMobile`，Release 为 `com.futuremusic`，开发测试和发行版本可并存。公开工程不绑定个人开发 Team。需要真机签名时在本机创建 `ios/Flutter/Signing.local.xcconfig`，写入 `DEVELOPMENT_TEAM = YOUR_TEAM_ID`；Debug / Profile / Release 均会读取此可选配置。该文件被 Git 忽略，签名私钥不入库。

本工程使用 Flutter 的 **Swift Package Manager** 集成；生成的插件包在 `ios/Flutter/ephemeral/Packages/FlutterGeneratedPluginSwiftPackage`。当前没有 Podfile，不能照抄旧模板要求执行 `pod install`。

```bash
flutter build ios --debug
flutter run -d <ios-device-id>
```

已签名 debug 产物在 `build/ios/iphoneos/Runner.app`。需要单独安装时可使用：

```bash
xcrun devicectl device install app --device <ios-device-id> build/ios/iphoneos/Runner.app
```

已配对、信任电脑、开启开发者模式且保持解锁的 iPhone 才能安装调试。已构建包可通过 `flutter run -d <ios-device-id> --use-application-binary=build/ios/iphoneos/Runner.app` 重新安装并连接调试。

模拟器或无签名构建仍可用于独立排查，但不代表真机安装通过：

```bash
flutter build ios --simulator
flutter build ios --release --no-codesign
```

用户自行签名安装时，在项目根目录执行：

```bash
bash scripts/build_unsigned_ipa.sh
# Flutter 未加入 PATH 时：
FLUTTER_BIN=/path/to/flutter/bin/flutter bash scripts/build_unsigned_ipa.sh
```

脚本执行 Release 无签名真机构建，校验 bundle ID 为 `com.futuremusic`，将 `Payload/Runner.app` 打包到 `build/ios/ipa/FutureMusic-<版本>-<构建号>-unsigned.ipa`，并生成 SHA-256 校验文件。可追加 `--build-name` / `--build-number` 等 Flutter 构建参数。产物需由用户使用匹配 `com.futuremusic` 的描述文件和证书重新签名后安装；本流程不读取或导出用户证书，不替用户安装发行版本。新包名使用独立应用数据，不会继承开发包的登录或本地队列。

需要 Xcode 管理签名/商店分发时可运行 `flutter build ipa --release`，按实际账号与签名选择导出方式。TestFlight / App Store 需要对应开发者资格与流程。

`UIBackgroundModes=audio` 已配置，用户已确认锁屏约 15 秒后续播。锁屏按钮、耳机、蓝牙、来电与音频中断恢复仍须逐项真机验收。

## 5. 配置与交付检查

- SDK 实测版本在 [环境报告](12-development-environment.md) 记录，Dart 随 Flutter 更新。
- 应用版本与桌面 `mygo.json` 独立。
- 环境配置只放非敏感常量；凭据、短期媒体 URL 和签名资料不写入日志或示例。
- HTTPS 证书验证保持启用，不为调试全局放开 ATS、Android cleartext 或不受信任证书。
- 当前保留 Flutter 模板图标；正式交付前替换自有图标并补充第三方身份、版本与许可证展示。
- 发布前保存产物版本、架构、签名方式与校验值，实测升级数据迁移和账号隔离。商店上架、外部发布属于后续任务。

2026-11-09 歌单编辑版本已通过 iOS 签名 debug 构建与 USB iPhone 覆盖安装，Android debug 构建与签名检查也已通过；产物、校验值和真实接口验收见 [迭代 09](iterations/09-playlist-editing.md)。

2026-11-09 歌手/专辑版本已通过 iOS 签名构建、USB iPhone 覆盖安装与正式 Flutter 调试启动；Android debug 包构建及签名检查通过，校验值见 [迭代 10](iterations/10-artist-and-album.md)。本机 SDK 自动 Git 版本检查曾阻塞启动，可用 `flutter --no-version-check run -d <ios-device-id> --debug` 跳过该检查；这不会关闭应用 HTTPS 验证。

## 开源构建与本地音源

锁文件当前使用 `https://pub.flutter-io.cn`，执行 `flutter pub get --enforce-lockfile` 前需设置相同的 `PUB_HOSTED_URL`；桌面 CI 已显式配置该值，避免干净环境将包源变更误认为依赖升级。

`assets/music_sources/` 只提交 `.gitkeep`，本地 `.js` 被 Git 忽略。没有脚本也可直接恢复依赖、运行测试和构建；应用使用官方播放接口，音乐源管理仍允许导入脚本。需要本地内置时将有权使用的 LX 脚本放在目录顶层，再重新构建，子目录不会被加载。

Git 忽略仅影响源码提交，不影响 Flutter assets 打包。本地目录中的脚本会进入 IPA、APK 和桌面包。公开分发时使用不含私有脚本的干净检出构建，或先将本地脚本移至项目外再构建并检查产物。既有 `build/` 包包含历史内置源，不能当作去除私有源后的公开版本。

普通测试仅使用合成协议数据。私有脚本兼容测试需显式设置 `PRIVATE_MUSIC_SOURCE_TESTS=1`，并在本地准备原文件；真实接口测试另需 `LIVE_MUSIC_SOURCE=1`，不会在普通 CI 中运行。

## Android 媒体服务资源校验

Android `audio_service` 通过资源名称动态读取通知控制图标。Release 资源裁剪必须保留 `audio_service_*`，规则位于 `android/app/src/main/res/raw/futuremusic_keep.xml`。缺少这些图标会导致 Android 13+ 构造媒体自定义操作抛出异常，使 MediaSession 无法更新且媒体前台服务无法启动；应用前台仍可能播放，后台取下一首则会受到系统限制。

打包后检查实际 APK（检查器从 PATH、`ANDROID_SDK_ROOT`、`ANDROID_HOME` 或本机 `android/local.properties` 找到 aapt2，也可显式传 `--aapt2`）：

```bash
python3 scripts/check_android_media_resources.py build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```

该检查验证最终资源表，不以 Debug 包通过代替 Release 包验证。

后台播放验收还必须覆盖“本曲自然结束 → 解析下一首 → 开始播放”，同时检查媒体服务持续处于前台，不能只验证应用前台手动切歌。系统播放状态在内部加载期间应保留播放意图，真正暂停和停止才释放服务；修复与设备证据见 [迭代 31](iterations/31-android-background-playback.md)。
