# FutureMusic

基于 Flutter / Dart 的第三方音乐客户端，支持网易云音乐和 QQ 音乐，面向 Android、iOS、macOS 与 Windows。应用直接连接音乐平台接口，无需单独部署后端服务。

## 功能

- **双平台音乐库**：在“我的”切换平台，账号、歌单、队列和播放记录按平台隔离。
- **登录**：网易云二维码和手机验证码；QQ 扫码、微信扫码及 QQ 音乐 App 授权。App 授权需要设备安装 QQ 音乐。
- **发现与搜索**：推荐、排行榜、多分类搜索、歌单、歌手、专辑、喜欢的音乐和最近播放。
- **播放**：队列管理、播放模式、音质选择、逐曲自动降级；下一首恢复用户设置的目标音质。
- **歌词**：普通与逐字歌词、进度同步、点击歌词跳转；可用性取决于平台和歌曲。
- **电台**：网易云私人 FM、心动模式，以及 QQ 猜你喜欢。
- **互动**：评论展示、发布、点赞和回复，按各平台实际接口能力提供。
- **可选音乐源**：LX 脚本导入、编辑、删除、切换及失败后自动切源，仅替换播放地址解析；登录和音乐库操作继续使用平台接口。仅接入网易云与 QQ 两个平台。
- **界面与桌面**：浅色、深色、跟随系统，大屏侧栏、常驻播放器、唱片与歌词双栏和键盘快捷键；macOS / Windows 支持应用音量调节、静音/恢复并记住音量。
- **Android TV 客户端模式**：自动识别 Android TV（也可在“我的 → 客户端模式”手动开关），适配遥控器方向键/OK/返回/媒体键与高对比度焦点高亮；支持局域网手机扫码输入搜索词与扫码上传/推送 LX 音乐源脚本，提供仅 `armeabi-v7a` 的低版本电视打包脚本（兼容 Android 9 / API 28 及以上）。

平台接口可能随上游调整而变化；音乐内容、账号权限和会员权益由对应服务提供方决定。本项目与网易云音乐、QQ 音乐没有官方关联。

## 平台与环境

| 平台 | 构建环境 | 验证情况 |
| --- | --- | --- |
| Android | Android SDK、Android Studio / JDK | 小米 HyperOS 4 已验证后台自然续播及媒体前台服务连续性；其他设备待验收 |
| iOS | macOS、Xcode、真机签名 | 已有构建、安装与真机登录播放记录 |
| macOS | macOS、Xcode | 已完成 Release 构建和签名校验；未配置 Developer ID / 公证 |
| Windows | Windows、Visual Studio C++ 桌面开发工具及 Windows SDK | 工程、音频插件和打包流程已接入，原生运行待验证 |

Android 音乐岛使用系统媒体通知：小米 HyperOS 真机已显示音乐超级岛；OPPO、vivo、荣耀的专用岛显示尚未验收，详见 [兼容性记录](docs/14-android-media-island.md)。

当前锁定环境为 **Flutter 3.47.9 / Dart 3.13.7**。依赖版本记录在 `pubspec.lock`；`third_party/quickjs_runtime/` 是必要的本地依赖，不应删除。构建和运行 Flutter 本身不需要 Node.js、Go 或 Rust。

## 快速开始

克隆仓库后，在包含 `pubspec.yaml` 的根目录运行：

```bash
export PUB_HOSTED_URL=https://pub.flutter-io.cn
flutter pub get --enforce-lockfile
flutter analyze
flutter test
flutter devices
flutter run -d <device-id>
```

锁文件使用 `pub.flutter-io.cn`，恢复依赖时需使用相同的包源；PowerShell 中使用 `$env:PUB_HOSTED_URL = "https://pub.flutter-io.cn"`。无需升级依赖。

也可用 `flutter run -d macos` 或 `flutter run -d windows` 启动对应桌面版本。不要重新执行 `flutter create .` 覆盖原生工程。

iOS 真机运行需要自己的开发者签名。在本机创建 `ios/Flutter/Signing.local.xcconfig`：

```xcconfig
DEVELOPMENT_TEAM = YOUR_TEAM_ID
```

该文件不会提交到 Git，工程不绑定个人开发 Team。需要时在 Xcode 中调整自己的 Bundle ID 与描述文件；不要提交证书、私钥或账号信息。

## 音乐源

公开仓库**不分发第三方音乐源脚本或服务密钥**。没有内置音源时应用正常启动，默认使用官方播放接口；可在“我的 → 音乐源管理”导入自己有权使用的 LX `.js` 文件，再开启“第三方播放音源”。支持多个源和失败后自动切换。

如需在自己的构建中预装音源，将脚本放入：

```text
assets/music_sources/
├── .gitkeep         # 仓库占位文件
├── your-source.js   # 本地文件，Git 忽略
└── another.js       # 本地文件，Git 忽略
```

启动时自动发现目录顶层的 `.js` 文件，无需修改 Dart 或 `pubspec.yaml`。已有设备保存的音源配置、修改和删除选择会继续保留。

**Git 忽略不代表不打包。** 该目录里的本地文件仍会进入 Flutter assets，脚本内容和密钥可从安装包提取。公开安装包应从没有私有脚本的干净检出构建；自行内置和分发时需取得脚本作者授权并保留许可声明。已有历史安装包不会因这次整理自动移除音源。

## 构建

```bash
# iOS 未签名 IPA，由使用者自行签名安装
bash scripts/build_unsigned_ipa.sh --build-number=11

# Android 仅 arm64-v8a
flutter build apk --release --target-platform android-arm64 --split-per-abi --build-number=11
# 检查发行包没有误删播放服务所需的动态图标（需 Python 3 / Android build-tools）
python3 scripts/check_android_media_resources.py build/app/outputs/flutter-apk/app-arm64-v8a-release.apk

# Android TV 仅 armeabi-v7a（兼容 Android 9 等低版本电视，不含 arm64-v8a）
bash scripts/build_android_tv_v7.sh

# macOS 完整 App ZIP 与 SHA-256
bash scripts/build_macos.sh --build-number=11
```

Windows 在 PowerShell 中运行：

```powershell
./scripts/build_windows.ps1
```

Release 包名为 `com.futuremusic`，开发包名与其独立。当前 Android Release 沿用调试签名，正式分发需自行配置发布 keystore；iOS IPA 需要有效签名才能安装，macOS 本地 ZIP 使用 ad-hoc 签名。产物位于 `build/`，不提交源码仓库。

完整步骤见 [构建与分发](docs/10-build-and-release.md)。GitHub Actions 的桌面工作流可手动触发构建并上传 artifact。

## 测试

普通测试使用假网络、合成账号和脚本，不需要私有音源或真实账号。真实接口测试默认跳过。保留本地原音源时，可以显式启用兼容测试：

```bash
PRIVATE_MUSIC_SOURCE_TESTS=1 flutter test test/music_source_runtime_test.dart test/music_source_bundled_test.dart
```

真实音乐源测试还需 `LIVE_MUSIC_SOURCE=1`，并安装可从 PATH 找到的 `ffprobe`（或设置 `FFPROBE_BIN`）。不要将真实凭据、服务返回或临时播放地址提交为测试数据。

## 目录

```text
lib/                    界面、业务、接口、播放器与存储
test/                   逻辑、协议与界面行为测试
android/ ios/           移动平台原生工程
macos/ windows/         桌面平台原生工程
assets/branding/        品牌资源
assets/music_sources/   本地可选音源，仅提交占位文件
third_party/            QuickJS 本地依赖与第三方许可证
scripts/                平台打包脚本
tool/                   资源生成与原生插件诊断工具
docs/                   设计、接口、构建和迭代说明
```

`.scratch/` 任务记录、参考截图、本机 SDK 配置、签名文件、日志和构建缓存已配置 Git 忽略。本地隐私导出可放在被忽略的 `local_data/`，不要散落在源码目录。品牌资源发布前应确认拥有相应授权。

## 许可证与来源

项目采用 [AGPL-3.0](LICENSE)。QQ 协议参考 [Kanade](https://github.com/LuckyLxi/kanade)，LX 协议参考 [lx-music-mobile](https://github.com/lyswhut/lx-music-mobile)。第三方代码和依赖保留各自许可证与版权声明，详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 和 [资料来源](docs/SOURCES.md)。本项目许可证不授予第三方音乐内容、品牌或音源脚本的分发权。
