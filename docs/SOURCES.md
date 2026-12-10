# 资料来源

资料核对日期：2026-11-06。技术文档用于约束方案；依赖和平台要求以初始化时的官方文档与实测为准。

## 当前项目

2026-11-12 项目已整理为根目录 Flutter 工程。Go 桌面端和 Kanade / 洛雪参考源码已移除；早期迭代里出现的原目录表示历史来源，不是运行或构建依赖。

- [项目 README](../README.md) 与 [锁定依赖](../pubspec.lock)。
- [网易云接口与会话](../lib/core/network/netease_repository.dart)、[EAPI](../lib/core/network/eapi.dart)。
- [QQ 接口](../lib/core/network/qq_repository.dart)、[QQ 协议](../lib/core/network/qq_protocol.dart)。
- [歌词与歌曲模型](../lib/core/models/music.dart)、[播放协调器](../lib/core/playback/playback_coordinator.dart)。
- [LX 运行时桥接](../lib/core/sources/lx_runtime.dart)。
- [项目许可证](../LICENSE) 与 [第三方声明](../THIRD_PARTY_NOTICES.md)。

QQ 协议历史参考 [Kanade](https://github.com/LuckyLxi/kanade) 的 Rust 实现；[GPL-3.0 许可证](../third_party/licenses/kanade-GPL-3.0.txt) 保留在本项目。网易云 Dart 实现依据原 Go 项目中的协议和行为移植，其来源记录保留在规格和迭代历史中。

## Flutter 与插件官方资料

- [Flutter SDK archive](https://docs.flutter.dev/install/archive)：平台、版本与发行归档。
- [升级 Flutter](https://docs.flutter.dev/install/upgrade)：stable 与升级流程。
- [应用架构建议](https://docs.flutter.dev/app-architecture/recommendations)：分离 UI / 数据层、状态和可测试边界。
- [Android 环境](https://docs.flutter.dev/platform-integration/android/setup)。
- [iOS 环境](https://docs.flutter.dev/platform-integration/ios/setup)。
- [Android 发布](https://docs.flutter.dev/deployment/android)。
- [iOS 发布](https://docs.flutter.dev/deployment/ios)。
- [just_audio](https://pub.dev/packages/just_audio)：播放能力、平台差异与网络配置。
- [audio_service](https://pub.dev/packages/audio_service)：后台播放、媒体通知和双端集成。
- [audio_session](https://pub.dev/packages/audio_session)：音频会话、中断与焦点。
- [Dio](https://pub.dev/packages/dio)：HTTP 与取消。
- [Riverpod](https://riverpod.dev/) 与 [go_router](https://pub.dev/packages/go_router)：状态/依赖与路由候选。
- [flutter_secure_storage](https://pub.dev/packages/flutter_secure_storage)、[Drift](https://drift.simonbinder.eu/)：凭据与结构化数据候选。
- [Flutter 中国镜像说明](https://docs.flutter.dev/community/china)：网络受限环境的可信镜像配置。

## 视觉参考

用户提供的三张截图保存在 [design/references](design/references)：[发现](design/references/01-discover.jpg)、[我的](design/references/02-library.jpg)、[播放](design/references/03-player.jpg)。截图只供内部需求沟通，不代表对应内容功能已纳入，不作为应用素材发布。

## 音质核查补充（2026-11-09）

[音质接口与切换设计](13-audio-quality.md) 记录了本项目 Go 的五档实现、维护版 `jyeffect / sky / jymaster / vivid` 参数证据，以及当前 v1 风控和 MP3 兼容播放的实测边界。公开源码证明参数路径，不能替代账号权益和设备解码验证。

- 2026-11-09：用户提供 FutureMusic `gemini-svg.svg`，原件保存在 `../assets/branding/logo.svg`，用于应用图标、开屏和全局配色；品牌资源说明见 `../assets/branding/README.md`，实现记录见 [迭代 11](iterations/11-brand-and-splash.md)。

## LX 音源协议参考（2026-11-12）

参考上游 [洛雪移动端](https://github.com/lyswhut/lx-music-mobile) 的 `src/types/user_api.d.ts`、`src/core/init/userApi/`、`android/app/src/main/assets/script/user-api-preload.js` 和 `src/utils/musicSdk/tx/musicInfo.js`。许可证为 [Apache-2.0](../third_party/licenses/lx-music-mobile-Apache-2.0.txt)。仅实现本项目 wy/tx musicUrl 所需子集；用户提供的脚本单独作为资产，内容与源密钥不复制到文档或样例。QuickJS 依赖和本地 Android 补丁见 [third_party/quickjs_runtime](../third_party/quickjs_runtime/FUTUREMUSIC_PATCH.md)。
