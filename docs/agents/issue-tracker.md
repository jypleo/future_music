# Issue tracker: Local Markdown

本项目的需求、规格与任务使用本地 Markdown，不创建远程 Issue。

## 文件约定

- 每个功能一个目录：`.scratch/<feature-slug>/`。
- 规格：`.scratch/<feature-slug>/spec.md`。
- 实现任务：`.scratch/<feature-slug>/issues/<NN>-<slug>.md`，从 01 编号，每个任务单独一个文件。
- 任务顶部使用 `Status:` 记录状态，名称见 `triage-labels.md`。
- 评论和讨论追加到文件底部的 `## Comments`。
- “发布到任务跟踪器”表示创建上述本地文件。
- “获取任务”表示读取用户提供的文件路径或对应编号。

## Wayfinder 约定

- 工作地图：`.scratch/<effort>/map.md`，包含 Notes、Decisions-so-far 和 Fog。
- 子任务：`.scratch/<effort>/issues/NN-<slug>.md`。
- `Type:` 使用 research、prototype、grilling 或 task。
- Wayfinder 子任务使用 `Status: claimed` / `Status: resolved` 记录领取和解决。
- 依赖使用 `Blocked by: NN, NN`；所有依赖均 resolved 后才能执行。
- 按编号选择未解决、未领取且无阻塞的任务；开始前先保存 claimed。
- 解决后追加 `## Answer`，保存 resolved，并在地图 Decisions-so-far 中追加结论和链接。
