# 音质接口核查与切换设计

核对日期：2026-11-09。关联需求：PLAY-07，任务 M4-04。状态：音质弹窗与切换已实现；iPhone 已验证标准、无损互切与进度/暂停保留。Hi-Res 请求样本实际降级返回无损，其他空间音频及母带的真实效果未验收。详见 [迭代 03](iterations/03-quality-and-lyrics.md)。

## 接口结论

存在可按档位请求音源的接口：`/api/song/enhance/player/url/v1`。当前 Go 的 `SongURL` 已经通过 EAPI 使用它，提交 `ids`、`level`、`encodeType`；MP3 档位用 `mp3`，无损和 Hi-Res 用 `flac`。不需要部署 Node 服务才能在 Dart 中接入。

该接口是网易云客户端协议，社区对其有实现和说明，并非网易云面向第三方承诺稳定的公开开发者 API。能提交某个 level，不代表当前曲目、当前账号或当前设备已能使用该音质。

另有音质详情接口 `/api/song/music/detail/get`，请求字段 `songId`；维护版模块对外称 `/song/music/detail?id=...`。可作为弹窗中曲目音质文件信息的候选数据源，不需要点击弹窗就为每个档位获取一次音源。它与账号能否完整播放、设备能否解码仍是不同判断，当前 Dart 尚未接入此详情接口或验证其响应字段；弹窗提供请求档位，实际可播放性和降级依据音源响应处理，不用未经确认的文件列表冒充账号权限。

| 界面档位 | level | 证据与本项目状态 |
| --- | --- | --- |
| 标准 | `standard` | 已接入兼容接口的码率选择；iPhone 标准档与无损互切通过 |
| 较高 | `higher` | 已接入兼容接口，参数契约测试通过；当前真机未单独采样 |
| 极高 / HQ | `exhigh` | 当前兼容接口实际返回档位，iPhone 连续播放已验证 |
| 无损 / SQ | `lossless` | 移动端网站 v1 以 FLAC 参数请求；iPhone 无损加载、播放与切换通过 |
| 高解析度无损 / Hi-Res | `hires` | 已接入；iPhone 样本返回 lossless，明确显示降级 |
| 高清臻音 / Spatial Audio | `jyeffect` | 2026-08-20 维护版明确更名；已接入 v1 参数；实际效果待验证 |
| 沉浸环绕声 / Surround Audio | `sky` | 社区维护者明确列出；已接入 v1 及 ste 参数；实际声道与渲染效果未验证 |
| 超清母带 / Master | `jymaster` | 社区维护者明确列出；已接入 v1 参数；实际母带效果未验证 |
| 臻音全景声 / Audio Vivid | `vivid` | 维护版 2026-08-16 增加支持；已接入网站 v1 请求，实际效果未验证，不能以 `dolby` 冒充 |

上述名称包含普通音质与空间音频处理，不把所有值视为同一条可简单比较的码率阶梯。截图标示的最高采样率、位深和声道数是产品描述，不能作为每首歌实际返回参数写死到 UI。

维护版提交还明确：`sky` 支持 `immerseType`（`c51 / ste / aac` 及后续 `c512 / ste2 / aac2`）；`vivid` 分支改变 `encodeType`，并使用单独的 Android 客户端参数与 `xeapi` 传输。维护版的原生传输不是本轮采用的路径。本轮验证网站 v1 GET 可在现有网页登录会话返回完整无损资源，因此所有高级档位先使用网站 v1 GET，vivid 请求 mp3、其他请求 flac，sky 选择 ste；不更改全局登录设备参数。服务端降级必须按返回 level 显示，不能用请求里的 encodeType 证明实际格式或效果。

## 与当前连续播放修复的关系

本机账号在原生 EAPI v1 音源请求曾返回 `-460`。用户确认切换蜂窝数据仍失败、官方 App 同账号同歌单可以连续播放。网站 MP3 接口 `GET /api/song/enhance/player/url`，参数 `ids` 与 `br=320000`，在同一会话返回完整资源，已验证手动切歌与自然续播，详见 [迭代 02](iterations/02-discovery-parity.md)。

普通三档继续使用已验证的 MP3 接口；无损及以上采用网站 v1 GET，已在 iPhone 返回并播放 lossless。原生 EAPI 风控没有被证明解除。两种端点分别保留 30 秒客户端冷却，同一端点冷却期间不实际发送新请求。

2026-11-11：切歌时获取音源或加载解码失败，会按当前歌曲逐级尝试：Hi-Res → 无损 → 极高 → 较高 → 标准；从用户偏好所在档位开始。空间音频/母带先尝试所选格式，再尝试上述普通格式，不轮流尝试其他空间效果。任一档位加载成功即停止降级，显示实际音质与降级提示；全部失败后才显示播放错误。自动降级不保存为全局偏好，下一首重新从全局偏好开始。切歌、停止及暂停/seek 的世代与意图校验保持有效；手动修改音质仍沿用失败保留原音源的行为。回归与设备验证边界见 [迭代 20](iterations/20-quality-fallback.md)。

## Flutter 接入设计

1. 播放页进度条下方显示实际音质中文名，点击打开暖黑金底部弹窗。已接入可点击的中文实际音质。
2. 弹窗展示选择状态、实际播放状态和可用性；可用性未知时不伪称已经支持，不仅凭截图硬编码账号 VIP / SVIP 权益。九档均可发起选择；界面说明高级档位取决于音源、权益与设备，所选偏好和实际播放分开展示。
3. 用户选择后由唯一 PlaybackCoordinator 发起切换。Repository 接收请求档位并返回实际档位、格式和必要媒体属性；视图不直接取 URL 或操作引擎。
4. 当前条目、队列索引和进度保留。新资源准备完成后恢复进度与用户播放/暂停意图；需要缓冲时明确显示。不能承诺无缝切换。
5. 选择过程中暂停、切歌、再次选择或登出都递增/核对世代，旧音质响应不能覆盖新曲目。获取新音源失败时尽量保留原音源和原音质，并给出明确原因。
6. 区分 requestedQuality 与 actualQuality。若服务端返回较低档位，显示实际结果和降级原因；空 URL、试听、权益不足分别处理。不能以所选按钮当作已播放相应音质的证据。
7. 网络偏好可后续分别保存 Wi-Fi / 蜂窝档位；本轮只定义当前歌曲切换，不把截图中的营销、调音师推荐等内容纳入纯音乐范围。

## 播放器验证门槛

现有 `just_audio` 适配器把 URL 交给 iOS / Android 原生播放器。Flutter 可以承载弹窗、参数和状态，但不会自动补足系统不支持的编解码或空间音频渲染能力。MP3 / FLAC 与 Audio Vivid、多声道等能力必须分别实测；获得文件地址、文件扩展名或成功加载都不足以证明正确空间效果。

交付切换功能前需覆盖：保留进度、保持暂停、快速重复选择、切歌迟到、登出取消、请求失败保留旧音源、实际档位降级、试看拒绝。测试用假网络与引擎；真机分别记录格式、实际音质、seek、后台和下一首，不能只验证弹窗勾选。

## 依据

- 原 Go 项目的 SongURL 与 Levels 是早期协议参考；源码已移除，当前音质与格式处理见 [音质模型](../lib/core/models/audio_quality.dart) 与下方网易云适配器。
- [移动端实际音源获取](../lib/core/network/netease_repository.dart)：当前 MP3 兼容路径与服务端限制保护。
- [播放协调器](../lib/core/playback/playback_coordinator.dart)、[原生音频适配](../lib/core/playback/audio_adapter.dart)。
- [社区维护者音质参数说明](https://github.com/Binaryify/NeteaseCloudMusicApi/issues/1747)：2023-06-14 明确列出八档并注明使用 v1。该仓库已归档；属于协议参考，不替代 2026 年真实请求验证。
- [维护版音质名称与沉浸声类型提交](https://github.com/NeteaseCloudMusicApiEnhanced/api-enhanced/commit/0957be6e76c7be43f713de9bba0fb5aee24d43d3)：2026-08-20 明确 `jyeffect` 为高清臻音，列出 `vivid` 与多种 immerseType。
- [维护版臻音全景声实现提交](https://github.com/NeteaseCloudMusicApiEnhanced/api-enhanced/commit/881267c56dbeb562993b3d3a20085602f9c74bc8)：2026-08-16 增加 `vivid` 分支和传输/客户端参数处理。本项目仅参考其合法音源参数，不引入歌曲解锁分支。
- [维护版音质详情模块](https://github.com/NeteaseCloudMusicApiEnhanced/api-enhanced/blob/main/module/song_music_detail.js)：确认 `/api/song/music/detail/get` 路径与 `songId` 字段。
- [海思 Audio Vivid 技术说明](https://www.hisilicon.com/cn/techtalk/audio-hdr-vivid)：说明编解码与空间音频技术边界，不证明本客户端或网易云接口已支持。

当前实现与验证范围见 [迭代 03](iterations/03-quality-and-lyrics.md)；不能把请求参数已接入视为所有空间音频效果已验收。
