# 本机开发环境

核对日期：2026-11-09；机器：Apple Silicon Mac。此文档记录本机事实，不是其他开发者机器的要求。

## Flutter / Dart

| 检查 | 状态 | 记录 |
| --- | --- | --- |
| Flutter | 已更新并实测 | 3.47.9 stable，revision `c197ca5199e9` |
| SDK 路径 | 已发现 | `$HOME/development/flutter` |
| Dart / DevTools | 已实测 | Dart 3.13.7，DevTools 2.60.0 |
| 更新前版本 | 历史记录 | Flutter 3.27.4 stable，Dart 3.6.2 |
| artifacts | 已补齐 | Engine revision `89c39edfdfae`；使用 `storage.flutter-io.cn` |
| doctor | 工具链通过 | Flutter、Android、Xcode、网络检查通过；此前 iPhone 不可用提示已通过连接、开启开发者模式解决 |
| Rosetta | 已安装 | 工具和原有 x86_64 adb 运行检查通过 |
| analyze / test | 已通过 | 最新 108 项测试；包含音质、歌词、推荐、模式、队列管理、个人音乐库、本机历史与账号隔离等回归 |

GitHub 完整历史传输曾中断，已通过官方 stable 的浅拉取和 3.47.9 tag 完成更新。Dart 和 engine 缓存配套更新。

## Android

| 检查 | 已发现 | 状态 |
| --- | --- | --- |
| Android Studio | `/Applications/Android Studio.app` | bundled JDK 可供 Flutter 构建使用 |
| SDK | `$HOME/Library/Android/sdk` | android-34/35/36；已补装 build-tools 36.0.0，原 35.0.0 保留 |
| Command-line Tools | `cmdline-tools/latest` | licenses 已接受，doctor 通过 |
| JDK | Studio bundled 21.0.7 | Flutter 使用该 JDK；shell 默认 Corretto 18 不作为推荐构建环境 |
| Gradle | 9.3.1 bin | wrapper 能启动，官方 SHA-256 校验通过 |
| NDK | 28.2.13676358 | 已接受 SDK license，自动下载安装完成 |
| AGP / Kotlin | 工程配置 | AGP 9.1.0、Kotlin 2.4.0；应用 debug APK 构建与签名校验通过 |
| ADB / 设备 | 可运行、无设备 | 当前没有 Android 实体机或启动中的模拟器 |

原 Gradle all 分发缓存曾报 `zip END header not found`。已将工程 wrapper 切换到更小的官方 bin 分发，并配置官方 SHA-256；下载文件校验后恢复本地缓存，Gradle 启动成功。

后续构建曾停在公开 Maven 的 `kotlin-compiler-embeddable:2.2.21` 下载。公开依赖地址用 curl 返回 200；Gradle 经本机原有代理的下载长时间无进展。使用 Studio JDK 21，并仅对本次构建的 Maven Central 设置 nonProxyHosts 后，依赖下载与工程配置恢复进展；全局代理配置未修改。随后已完成 Flutter 要求的 NDK 28.2.13676358 自动下载安装。Google Maven 直连也验证可达，并加入本次 nonProxyHosts。单个 Kotlin 2.3.0 插件下载缓慢，使用独立下载、核对 Maven 官方摘要后复用内容寻址缓存。随后补齐 Build-Tools 36.0.0 与 Flutter 引擎；`:app:assembleDebug` 成功，APK 签名与包信息检查通过。顶层 assembleDebug 还会触发插件独立产物任务，本轮改为应用模块任务完成 APK。详见迭代记录。

## iOS

| 检查 | 已发现 | 状态 |
| --- | --- | --- |
| Xcode | `/Applications/Xcode.app` | 27.0 (27A266a)，doctor 通过 |
| CocoaPods | 1.16.2 | 已安装；本工程当前使用 SPM，无 Podfile |
| Flutter 插件集成 | Swift Package Manager | iOS 签名构建已通过 |
| 最低系统 | iOS 15.0 | 以工程配置为准 |
| USB 真机 | iPhone Air / iOS 27.2 (24B119) | 已配对、开启开发者模式、安装并运行 |
| 签名 | 本机现有开发 Team | 自动签名成功；bundle ID `dev.wyny.mygoMusicMobile` |
| Flutter 调试 | 已连通 | VM service、热重载与热重启成功 |
| 真实服务 | 已验证主要切片 | 登录后个人歌单、搜索、登录恢复、发现页和真实歌曲播放通过；网站 MP3 接口的手动及自然切歌样本通过 |
| 后台 | 部分实测通过 | 用户确认锁屏约 15 秒后继续播放；完整系统控制/中断矩阵未完成 |
| 模拟器 | 已配置、未用于本轮验收 | 发现 iOS 18.2、26.5、27.0 运行时 |

封面加载曾出现 CDN 403：Flutter NetworkImage 追加自定义 User-Agent，产生两个值。独立 ArtworkImage 使用 headers.set 后，同一公开图片请求返回 200，真机搜索列表与迷你播放器封面已目视确认恢复。错误提示不包含图片 URI。

## 复核与隐私

```bash
flutter --version
flutter doctor -v
flutter devices
xcodebuild -version
flutter analyze
flutter test
```

长时间版本检查可临时加 `--no-version-check`；它只跳过远端检查。设备标识仅用于本地命令，不写入文档；真实账号、二维码与原始手机截图不作为仓库测试数据。

`.zshrc` 原清华镜像未提供新 artifacts，已备份并仅替换 Flutter / Dart 两行：`FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn`、`PUB_HOSTED_URL=https://pub.flutter-io.cn`。备份为 `$HOME/.zshrc.before-mygo-flutter-20261106`。已有终端可能仍继承旧值，构建时显式设置以上变量。

下一步需要完成 Android 设备安装与运行验收，以及双端锁屏按钮、耳机、蓝牙与来电恢复矩阵。doctor 通过不等于这些行为已通过。
