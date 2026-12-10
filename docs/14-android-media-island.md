# Android 音乐岛兼容性

核对日期：2026-11-12。范围限定小米、OPPO、vivo、荣耀。

FutureMusic 使用 Android 标准 MediaSession 和 MediaStyle 媒体通知，歌曲、封面、播放状态及控制按钮来自同一个 AudioHandler。系统决定是否将媒体通知呈现在岛或胶囊中，应用不另画悬浮窗。

| 品牌 | 当前实现与证据 | 验证边界 |
| --- | --- | --- |
| 小米超级岛 | 官方指南明确音乐、视频、音频接入媒体通知后自动上岛；已实现该路径 | 小米 Android 17 / HyperOS 4 真机桌面已显示音乐封面与播放动效；仅 FutureMusic 会话处于 PLAYING |
| OPPO 流体云 | 已提供标准 Android 媒体通知与控制 | 无目标真机，未确认本应用在流体云中的显示；不能据此宣称专用流体云适配完成 |
| vivo 原子岛 | 已提供标准 Android 媒体通知与控制；官方另有原子岛接口与模板协议 | 未验证音乐场景的接入资格与目标真机显示，尚未加入厂商接口 |
| 荣耀灵动胶囊 / 荣耀岛 | 已提供标准 Android 媒体通知与控制 | 尚未确认适用于本应用音乐播放的公开专用接口，无目标真机验收 |

## 小米锁屏音乐卡片

2026-11-12 在同一台小米 Android 17 / HyperOS 4 上补充验收：亮屏锁屏可显示 FutureMusic 音乐卡片；构建 15 的暂停、继续、下一曲均由用户操作确认正常。系统使用标准媒体会话和媒体通知，无另建锁屏页面或额外厂商接口。

息屏时 SystemUI 卡片透明度为 0，亮屏锁屏时恢复为 1；这不能作为息屏显示 AOD 音乐卡片的承诺。排查期间也遇到过卡片可见但控制无响应，重新创建媒体会话后恢复，最初触发原因尚未确定。不要将本次恢复描述为已定位并修复了特定代码缺陷。完整证据见 [迭代 32](iterations/32-android-lockscreen-controls.md)。

各家的业务实时卡片接口并不等同于音乐接入接口。厂商方案可能涉及模板、场景审核或服务资格，需要核对音乐场景后再接入。当前不添加没有实际效果的品牌开关。

## 来源

- [小米超级岛开发指南，第六节媒体通知接入](https://dev.mi.com/xiaomihyperos/documentation/detail?pId=2131)：明确“接入媒体通知能力后，将自动上岛”。
- [小米媒体通知指南](https://dev.mi.com/xiaomihyperos/documentation/detail?pId=2161)。
- [Android 媒体控件](https://developer.android.com/media/implement/surfaces/mobile)。
- [OPPO 开放平台流体云文档入口](https://open.oppomobile.com/documentation/page/info?id=12525)：页面正文依赖网站加载，本次未据此确认音乐接入条件。
- [阿里云 OPPO 流体云推送指南](https://help.aliyun.com/zh/document_detail/2997310.html)：列出的打车、配送、取餐等业务模板和接入凭据不能作为音乐场景已支持的证据。
- [vivo 原子岛接口文档](https://dev.vivo.com.cn/documentCenter/doc/896)：提供创建、更新、结束等接口；接口存在不代表本应用音乐场景已获支持。

## 后续真机验收

在目标系统上检查：前台开始播放后回桌面、自然切歌、岛内暂停与继续、封面更新、耳机断开、停止播放后退出活动展示。记录实际机型、系统和应用构建版本；未经上述操作验证的品牌保持“未验证”。
