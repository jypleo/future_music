# FutureMusic 开发约定

## 项目与边界

- 本目录就是 Flutter 项目根目录，面向 Android、iOS、macOS、Windows；在根目录执行 Flutter 命令。
- 阅读 README 与当前任务相关的规格；实际功能与验收证据见 `docs/iterations/`。早期文档中的 Go 和参考客户端路径只表示历史来源。
- 页面通过 Riverpod 与唯一 PlaybackCoordinator / AudioHandler 操作音频和队列，播放 URL 由接口层解析。
- Domain 模型独立于 Flutter、插件 DTO 和平台通道；接口层处理服务端异常和字段兼容。
- 用户切换、切歌、搜索和音源异步结果保留取消或世代校验；账号与音乐平台的凭据、队列、历史隔离。
- 原生代码处理插件不足的平台能力；应用使用 Dart 业务实现，不引入 Go / Rust 运行时或常驻后端。
- Cookie、真实用户返回、短期媒体 URL、签名私钥与设备隐私仅用于本地运行，不写入源码、日志或测试样例。
- 依赖版本由 `pubspec.lock` 固定。`third_party/quickjs_runtime/` 是音乐源运行所需的本地依赖，修改时保留补丁和许可。

## 验证与交付

- 为可破坏的行为写测试：输入结果、播放队列、竞态、歌词时间轴、协议解析、凭据隔离及刚修复的回归；测试开头用一句话说明行为。
- 用假网络、假引擎和可控异步门控验证逻辑；真实接口测试通过环境变量显式启用，普通测试不依赖账号和墙上时钟。
- UI 测试通过语义标识和输入检查状态，不重复断言标签清单、默认设置或表单行顺序。视觉变化通过截图审查。
- Dart 修改后运行 `dart format`、`flutter analyze` 和相关 `flutter test`；提交前运行全量测试，新 UI 行为连续验证五轮，修复或删除不稳定测试。
- 移动目录或调整原生插件后，从新根目录恢复依赖并验证构建。构建产物在 `build/`；文档和脚本使用项目内相对路径。
- 平台构建、模拟器、真实账号和真机音频分别记录证据；未执行的平台明确标记未验证。
- 每次迭代记录实现、验证、失败项与下一步，模板见 `docs/templates/iteration.md`。

## 任务与领域文档

- 本地 Markdown 任务与规格放在 `.scratch/<feature>/`，约定见 [issue-tracker](docs/agents/issue-tracker.md)。
- 五种默认分流状态见 [triage-labels](docs/agents/triage-labels.md)。
- 探索术语或架构决策时按 [domain](docs/agents/domain.md) 阅读已有 `GLOSSARY.md` 与 `docs/adr/`。
