# 接口与数据契约

QQ 模式于 2026-11-11 接入，采用独立 `QqRepository`；下表历史 Go 路径均指网易云。QQ 协议来自迁移前的 Kanade `rust/src/qq/` 实现，能力与验收边界见 [迭代 21](iterations/21-qq-music-mode.md)。普通请求签名对应发送的精确 JSON 文本，走 `u.y.qq.com/cgi-bin/musics.fcg`；桌面读取/私人歌单写入走 `u6.y.qq.com/cgi-bin/musicu.fcg`，喜欢写入采用 Android musicu 上下文。QQ 扫码经 `ptqrshow` / `ptqrlogin`、`check_sig`、graph OAuth 后调用 `QQConnectLogin.LoginServer.QQLogin`。所有 POST 单次发送，只有 GET 瞬时错误有限重试；不直接复制参考项目对 POST 的失败回放。

QQ 搜索包括单曲、歌手、专辑、歌单、用户；游客单曲使用旧 JSONP CGI，其余使用 SearchCgiService。音源从 TrackInfo 恢复 MID 后调用 `music.vkey.GetVkey.UrlGetVkey`，文件名保留双 media MID；普通五档复用播放器降级链，不接受试听或加密资源。LRC、榜单、推荐、评论与回复已接入；不把参考项目未实现的 QRC 解密、评论发布/点赞、歌单收藏写入或网易云 FM 专有动作宣称为 QQ 已支持。公共读取已实测，完整授权、私人写入及原生音频待真机验收。

2026-11-12 QQ 完整扫码授权已在 iPhone 构建号 4 通过用户确认。check_sig 会返回多域同名 Cookie，必须按域/路径/过期及删除规则筛选 graph.qq.com 票据，不能用名称合并；g_tk 必须对应实际发送的 p_skey。详见 [迭代 22](iterations/22-qq-oauth-cookies.md)。私人写入及原生音频仍未因本次登录通过而视为已验收。

## 1. 来源与可信边界

本表来自 2026-11-06 当前目录 Go 实现，不代表网易云公开稳定 API 或移动端实测通过。Dart 必须通过样例契约测试和受控真实请求验证；服务端字段、登录风控和权益可能变化。无需先部署第三方 Node API。

历史参考为原 Go 项目的 `internal/netease/` 与 `internal/lyrics/`，已在 Flutter 独立化时移除。当前可执行实现见 [网易云适配器](../lib/core/network/netease_repository.dart)、[EAPI](../lib/core/network/eapi.dart) 和 [歌词模型](../lib/core/models/music.dart)；以下 Go 入口列保留为历史协议映射，不是构建依赖。

## 2. 接口映射

GET/POST 标记对应 Go 当前实现；“EAPI”指经过 `eapiPost` 的 POST，不能把原始路径当普通 JSON HTTP 接口使用。

| 能力 | Go 入口 | 当前路径 / 传输 | 阶段 |
| --- | --- | --- | --- |
| QR key | QRKey | Go 为 EAPI；移动端使用 `https://music.163.com/api/login/qrcode/unikey?type=3` · GET | 已接入，真实 GET challenge 与 EAPI 轮询兼容验证通过 |
| QR 轮询 | QRCheck | `/api/login/qrcode/client/login` · EAPI | M2 |
| 手机短信验证码 | SendSMSCode / LoginWithSMS | `/api/sms/captcha/sent`、`/api/w/login/cellphone` · weapi（AES-CBC + RSA） | 已接入 |
| 当前账号 | Account | `/api/nuser/account/get` · GET | M2 |
| 退出 | Logout | `/api/logout` · POST | M2 |
| 个人歌单 | UserPlaylists | `/api/user/playlist` · GET | M3 |
| 喜欢歌单曲目 | PlaylistDetail | `/weapi/v6/playlist/detail` · POST | M3 |
| 喜欢操作 | Like | `/api/radio/like` · EAPI | M3 |
| 游客歌单 | FeaturedPlaylists | `/api/personalized/playlist` · GET | M2 |
| 推荐歌单 | RecommendedPlaylists | `/api/v1/discovery/recommend/resource` · GET | M3 |
| 每日歌曲 | DailySongs | `/api/v3/discovery/recommend/songs` · GET | M3 |
| 搜索 | SearchPage | `/api/cloudsearch/pc` · GET | M2 |
| 搜索建议 | SearchSuggest | `/api/search/suggest/web` · GET | M4 |
| 排行榜 | Charts | `/api/toplist/detail` · GET | M4 |
| 歌单详情 | PlaylistDetail | `/api/v6/playlist/detail` · GET | M2 |
| 歌曲批量详情 | SongDetails | `/api/v3/song/detail` · EAPI | M2 |
| 播放资源 | SongURL（桌面） | 桌面 `/api/song/enhance/player/url/v1` · EAPI；移动端普通音质 `/api/song/enhance/player/url` · GET + br，高级档位 `/api/song/enhance/player/url/v1` · GET + level | M2 |
| 普通/翻译歌词 | Lyrics | `/api/song/lyric` · GET | M3 |
| 逐字歌词 | Lyrics | `/api/song/lyric/v1` · EAPI | M4 |
| 歌手 | ArtistDetail / ArtistLatestSongs | `/api/v1/artist/:id` GET / `/api/v1/artist/songs` POST | 已接入；最新为网站表单，取前 100 首并补取歌曲详情 |
| 专辑 | AlbumDetail / ArtistAlbums | `/api/v1/album/:id` / `/api/artist/albums/:id` · GET | 已接入；每批 30 专辑 |
| 歌单写操作 | Create/Rename/Add/Remove/Delete | `/api/playlist/create`、`/api/playlist/update/name`、`/api/playlist/manipulate/tracks`、`/api/playlist/remove` · EAPI | M4 |
| 收藏歌单 | SubscribePlaylist | `/api/playlist/subscribe`、`/api/playlist/unsubscribe` · EAPI | M4 |
| 私人 FM | PersonalFM / FMTrash | `/api/v1/radio/get`、`/api/radio/trash/add` · EAPI | M4 |
| 心动 | HeartMode | `/api/playmode/intelligence/list` · EAPI | M4 |
| 云端最近播放 | RecentPlays | `/api/play-record/song/list` · EAPI | M5 |
| 评论 | ThreadComments / LikeComment | `/api/v1/resource/comments/:thread` GET、`/api/v1/comment/like`或`unlike` EAPI | M5 |

歌单分页参数和“返回完整 ID、详情分批补全”需与源码行为逐项核对。不能仅用 `limit=200` 的返回作为全部个人歌单；分页直到结束并设置合理最大保护值。

发现页现已按 Go `loadHome` / `homePage` 使用每日歌曲、登录推荐歌单、榜单和 30 个通用歌单，保留服务顺序；实现和实测见 [迭代 02](iterations/02-discovery-parity.md)。原生 v1 播放接口曾返回 `-460`；移动端改用网站 MP3 接口后，iPhone 手动切歌和自然续播通过。此证据不代表 v1 风控解除或高级音质通过。

## 3. EAPI 移植规格

当前加密约束：JSON UTF-8；摘要为 `MD5("nobody" + path + "use" + json + "md5forencrypt")`；明文拼接路径、`-36cd479b6b5-`、JSON、分隔符和小写摘要；AES-128-ECB + PKCS#7；输出大写十六进制。

密钥与设备头以现有 Go 实现为协议参考。Dart 序列化必须使“摘要输入”和“加密输入”使用同一份 JSON 字节。跨语言固定样例应显式固定字段顺序或直接使用固定 JSON 文本，不要求两个运行时默认 Map 序列化完全相同。

传输使用 `https://interfacepc.music.163.com/eapi/` + 去掉 `/api/` 前缀的路径，表单字段 `params`。头中 deviceId、requestId、时间、Cookie 的处理需独立测试。不要在移动端随意改成 Android/iPhone 指纹后假定登录仍可用；先验证现有已知协议，再记录必要差异。

## 4. Cookie、会话与设备

普通接口站点是 `https://music.163.com`；EAPI 是另一个域名。Go 显式把 EAPI 响应 Cookie 归到站点 jar，Dart 必须实现同等逻辑，不能依赖 HTTP 客户端跨域自动携带。

持久化凭据以 `MUSIC_U`、`__csrf` 等实际必要字段为白名单；其他协议 Cookie按真实行为归类。设备 ID 本地生成且稳定，退出账号不随意更换；清除全部应用数据后可重新生成。

凭据写安全存储；HTTP 日志禁止打印 Cookie、Set-Cookie、请求体中的凭据和媒体 URL。轮询不使用普通“非 200 必报错”拦截器吞掉 `800–803` 状态。

## 5. 核心领域模型（拟定）

| 模型 | 关键字段 / 规则 |
| --- | --- |
| Song | id、title、artists、album、durationMs?、artwork、privilege；没有 programId/podcastId |
| SongPrivilege | available、maxBitrate?、reason?；未知权益区别于明确禁止 |
| Playlist | id、name、cover、creator、trackCount、orderedTrackIds、subscribed、ownership |
| MediaResource | songId、url、actualQuality、codec、size?、expiry?、trial；只短期内存持有 |
| QueueEntry | entryId、songId、sourceContext；同一 songId 可有多个 entryId |
| LyricLine / Word | startMs、endMs?、text、translation?、words；时间排序且边界合法 |
| SessionIdentity | accountId、profile、epoch；不把 Cookie 放进 UI 状态 |

歌曲、歌单、专辑缺失字段不应导致整个页面崩溃；关键 ID 或内容类型不符时返回协议异常，而非制造虚假可播放条目。搜索类型开放单曲（1）、歌手（100）、专辑（10）、歌单（1000）和用户（1002），忽略播客相关 DTO；分类搜索与真实设备验证边界见 [迭代 12](iterations/12-category-search.md)。

## 6. 播放权益与 URL

客户端尊重服务端实际返回的可播放性；付费、下架、空 URL 和试看区间分别处理。沿用当前桌面产品“不把试看当完整歌曲播放”的策略，不能仅依据 fee 判断已登录用户权益。

请求音质与实际音质分开。`standard / higher / exhigh / lossless / hires` 是桌面现有协议值，移动端已接入普通三档码率选择以及网站 v1 GET 的高级 level 请求；实际返回与偏好分开。高级档位和后续交互见 [音质接口核查](13-audio-quality.md)。UI 显示实际返回结果；未知值标记未知，不能默认为已达到请求品质。

不在数据库保存短期 URL。恢复队列和 403/过期时按歌曲与账号重新获取，刷新一次仍失败则交给播放策略。HTTP URL 优先验证等价 HTTPS 能力，不能为了单个资源给应用开放全局明文或绕过证书校验。

## 7. 超时与重试

初始建议连接 10 秒、读取 20 秒；QR、列表、媒体加载分开设置并在实测后调整。GET 读取允许有限退避重试；写请求不自动盲重试，必须查询或按最终状态协调，避免重复创建歌单。

当前 GET 最多请求 3 次，退避 250 / 750 毫秒，仅针对连接/收发超时与暂时性 HTTP 状态重试；登录取消或账号变更后不再发起旧请求的重试。二维码生成改用已验证的 type-3 GET 接口，沿用同一重试策略；二维码轮询和确认保留 EAPI POST，不自动重试。限流、业务拒绝与格式异常不盲重试，详见 [迭代 19](iterations/19-qr-first-login.md)。

认证失败触发一次集中会话处理；数十个并发请求不重复弹登录页。网络断开不能直接删除账号凭据。每条用户写操作记录可回滚状态，错误反馈不只依赖日志。

## 8. 验证样例与完成标准

M2 先从现有 Go 测试提取不含账号的加密和解析样例：固定 JSON 密文、Unicode/填充边界、QR 状态、旧新 Song DTO、空 URL/试看、缺失字段、重复歌曲与歌词时间。

真实接口验证需记录时间、平台、接口类别与脱敏结果；正常测试不访问网络。固定样例一致不意味着在线登录成功，两类证据分别保留。

## 9. 歌单写接口接入（2026-11-09）

移动端已接入上述 Go 歌单写接口及收藏接口，成功码、创建 ID 回退、512 兼容重发和 502 重复项已有离线契约回归；真实服务结果与平台证据见 [迭代 09](iterations/09-playlist-editing.md)。未知创建结果先查询个人歌单，不自动重发；同歌单写入串行互斥，旧账号响应不更新新账号。

歌手关注沿用 Go `FollowArtist`：网站表单 POST `/api/artist/sub` / `/api/artist/unsub`，参数 `artistId`、`artistIds`；服务端明确成功后更新，不自动重试。Song 新增可选 `artists` 引用和 `albumId`；无 ID 的旧快照在用户点入口时补取详情，不能用名字制造路由。详情需核对返回实体 ID，最新歌曲按原始 ID 序列补全，分页按原始行数推进 offset。实现与验证见 [迭代 10](iterations/10-artist-and-album.md)。

## 第三方播放接口（2026-11-12）

“我的”开关启用后，仅播放 URL 来自 LX JS 源；其他接口继续官方协议。网易云 `songmid` 为 numeric ID 字符串，QQ `songmid` 为官方 MID，`songId` 保留 numeric ID；不传账号 Cookie。普通音质 standard/higher/exhigh/lossless/hires 分别映射 128k/192k/320k/flac/flac24bit（或脚本注册的 hires），按注册能力请求，失败走逐曲降级链；未注册效果不冒充可用。HTTP 媒体 URL 转 HTTPS；不兼容或全档失败显示错误，不暗中回官方播放。只支持 wy/tx 的 musicUrl，脚本的 lyric/pic/其他平台不接入。见 [迭代 23](iterations/23-external-music-source.md)。

## QQ 音乐微信与 App 授权（2026-11-12）

微信 `open.weixin.qq.com/connect/qrconnect` 生成登录二维码，`lp.open.weixin.qq.com/connect/l/qrconnect` 长轮询后，用 wx_code + strAppid 调用 music.login.LoginServer.Login，tmeLoginType=1。App 授权以独立 GetSession 的 uid/sid 调 CreateQRCode，先通过 mu.y.qq.com 的 MQTT5 WSS 完成订阅，再开放二维码/同机入口。cookies 推送里的 token 用原授权公参 + tmeLoginType=6 换正式 musickey，不直接持久化临时 Cookie。全程取消和存储世代检查，授权 POST 不重试。真实验证边界见 [迭代 24](iterations/24-qq-wechat-and-app-login.md)。
