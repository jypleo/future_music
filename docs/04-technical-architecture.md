# 技术架构

2026-11-11 多平台接入：`PlatformRepository` 是网易云与 QQ 的共同接口，两个 Dart adapter 各自处理协议及安全会话。`app/platform_controller.dart` 串行切换 adapter、存储上下文和页面数据，保持唯一 `PlaybackCoordinator` / 原生引擎。先取消旧登录和播放世代、停止音频、写完旧快照/历史/音质，再恢复目标平台的暂停队列并更新路由。旧搜索和音源响应不得更新新平台；主题仍为应用级设置。QQ 协议参考迁移前的 Kanade `rust/src/qq/` 实现，不引入 Rust FFI。实现与验证见 [迭代 21](iterations/21-qq-music-mode.md)。下文早期目录与候选方案保留其原有时间范围。

## 1. 已确定的方向

Flutter 负责界面，Dart 实现业务、接口与状态；Android / iOS 原生层仅承担插件所需的平台集成。不引入 Go FFI、`gomobile` 或服务端网关作为默认依赖。目标是可独立安装的移动应用。

采用按功能组织的分层结构，分清 UI、业务模型和平台设施即可，不为每个 getter 创建抽象层。页面不可直接调用 HTTP、数据库或音频插件。

## 2. 当前目录与扩展边界

截至 2026-11-09，已存在的主要结构如下。登录暂在音乐库页实现，状态组装位于 `app/providers.dart`，尚未拆分独立 SessionController。数据库与队列恢复尚未实现。

```text
lib/
  main.dart
  app/                  # 启动、路由、主题、依赖组装
  core/
    network/            # HTTP、Cookie、EAPI、错误归一化
    storage/            # 可注入的安全凭据存储
    playback/           # Coordinator、AudioHandler、音频适配器
    models/             # Song、Playlist、QueueEntry、PlaybackSnapshot
    widgets/            # 跨页迷你播放器、歌曲行、页面状态
  features/
    discover/
    search/
    library/
    playlist/
    now_playing/
test/                   # 对应功能的确定性测试
docs/
android/
ios/
```

歌手、专辑、设置和 integration_test 目录留待对应功能需要时创建。后续各功能可按需要拆分 data/domain/presentation；只有多个入口共享或具有独立规则的动作才建立 use case。下文生命周期、错误模型和启动恢复是目标约束，不能代替迭代记录中的实际完成状态。

## 3. 依赖候选与采用条件

| 能力 | 候选 | 采用前需要验证 |
| --- | --- | --- |
| 状态与依赖注入 | flutter_riverpod | 页面状态与长期播放服务生命周期分开 |
| 声明式导航 | go_router | 三根分支、模态播放页和系统返回 |
| HTTP | dio | 超时、取消、Cookie、响应脱敏 |
| 加密 | pointycastle + crypto | EAPI AES-128-ECB / PKCS#7、MD5 与 Go 固定样例一致 |
| 播放引擎 | just_audio | 双端 HTTPS、MP3/FLAC、seek、短期 URL、系统中断 |
| 后台与媒体控制 | audio_service | Android foreground service、iOS background audio、锁屏控制 |
| 音频会话 | audio_session | 音频焦点、来电、导航、耳机断开策略 |
| 安全凭据 | flutter_secure_storage | 真机保存/恢复/删除、备份策略和失败恢复 |
| 结构化持久化 | drift / SQLite | 模式迁移、事务、账号分区、后台写入；按最终插件组合验证 |
| 少量偏好 | shared_preferences | 只存主题等非敏感小数据，不能存队列或 Cookie |
| 路径与封面 | path_provider / cached_network_image | 文件生命周期和封面缓存配额 |
| 二维码 | qr_flutter | 显示现有登录 URL，不额外申请相机权限 |

首版已安装并锁定 Riverpod、go_router、Dio、crypto、PointyCastle、just_audio、audio_service、audio_session、flutter_secure_storage、shared_preferences、path_provider 与 qr_flutter；实际版本记录在应用 `pubspec.yaml` / `pubspec.lock`。Drift 与持久化图片缓存尚未采用。封面使用自有 ArtworkImage / HttpClient 和 Flutter 内存 ImageCache，覆盖 CDN 请求头并限制下载大小与解码尺寸；不能把它称为离线缓存。iOS 真机安装已通过，Android 包结果见迭代记录。音频流缓存单独在 M4 验证。

## 4. 状态与生命周期

- **SessionController**：游客/恢复中/已登录/过期/退出中，维护 accountEpoch。退出递增 epoch 并取消个人请求。
- **Repository**：持有可注入 HTTP、存储和时钟；对外返回业务结果，不泄漏 Cookie 或加密细节。
- **页面 Controller**：只管理查询、分页和展示状态；离开页面取消短期任务。
- **PlaybackCoordinator / AudioHandler**：应用级单实例，所有音频命令和队列变更的唯一入口；处理后台和系统控制。
- **PlaybackSnapshot**：不可变投影，页面订阅所需字段，进度流不导致整页与所有列表每次重建。

播放来源是服务状态，播放 UI 不把 `isPlaying` 自己翻转当作成功。区分用户意图、缓冲状态、引擎实际状态和错误。

## 5. 并发规则

搜索使用 queryEpoch，登录使用 accountEpoch，切歌与 URL/歌词/封面使用 playbackGeneration。异步返回先核对 epoch，再写入状态。

同一队列命令通过 Coordinator 串行提交；慢速 I/O 在命令之外准备，但完成时需重新验证条目身份和 generation。取消请求不代表服务端未执行；喜欢等写操作还需按资源归并最终意图。

登出先停止并清理当前账号的播放/媒体状态，取消请求、删除凭据，再切换游客数据空间。用户主动退出不因为远端 logout 失败而保留本机会话。

## 6. 数据与错误

统一 `AppFailure` 包含 category、可重试性、操作上下文与脱敏诊断码。至少区分网络、超时、会话失效、权限、内容不可用、协议异常、解码、存储和平台错误。

领域层 ID 统一用字符串，避免 DTO 混合整型与字符串或后续传输精度问题；时间为毫秒整数；可选 duration 不用 0 冒充已知长度。DTO 兼容服务端 `ar/artists`、`al/album` 等差异，领域层不重复分支。

## 7. 启动与性能

启动先读取非敏感偏好与最小播放快照，建立界面；凭据恢复、账号确认和推荐加载异步执行。不能为了拉取全部歌单而阻塞首屏。

唱片动效只在页面可见且播放时运行；歌词只更新附近行。长列表懒构建，封面解码尺寸受控。后台不运行装饰动画，音频服务继续工作不依赖 Flutter 页面保持可见。

EAPI 单次加密先测量；大量歌词解析或数据转换超过预算时再放 isolate，不为每个 HTTP 请求创建 isolate。

## 8. 技术验证关口

M1 验证插件组合与双端最小构建；M2 验证真实协议与单曲；M3 验证后台、锁屏、会话和完整闭环；M4 才承诺缓存/逐字/高级推荐。任何平台能力验证失败都记录具体设备、版本与复现步骤。

## 第三方播放音源（2026-11-12）

`MusicSourceController` 只作为唯一播放器的 streamResolver；关闭时调用官方 stream，开启时以官方歌曲 ID/MID 调用隔离 QuickJS worker 的 LX musicUrl。官方业务 Repository 不替换，页面不能直接取播放 URL。候选脚本验证后原子提交，切换先暂停并递增播放世代，保留队列/进度。HTTP 与账号客户端隔离，脚本无官方 Cookie/凭据。实现与原生依赖补丁见 [迭代 23](iterations/23-external-music-source.md)。
