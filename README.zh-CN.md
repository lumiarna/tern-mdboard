<p align="right"><a href="./README.md">English</a> | <strong>简体中文</strong></p>

<p align="center">
  <img src="./assets/readme/hero.svg" width="100%" alt="tern-mdboard：纯 Markdown 任务直连 Tern 多维看板，串联 omp 会话与 Worktree 自动收口">
</p>

`tern-mdboard`（`MD Board`）是面向 [Tern](https://stencil.so/tern) 用户的原生 Markdown 任务看板插件。它直接读写本地 `.md` 文件（兼容 Obsidian Tasks 语法），在终端内串联任务排期、[`omp`](https://omp.sh) Agent 会话与 Git Worktree 开发收口。

> 首次使用见[新手使用指南](./docs/getting-started.md)，可在 5 分钟内完成最小配置。

## 主看板预览

<p align="center">
  <img src="./assets/readme/board-overview.png" width="100%" alt="tern-mdboard 主看板优先级视图：卡片展示左侧实时 Agent 状态彩条、硬截止、日期、标签、周期规则以及 omp 会话与 Worktree 分支关联；选中卡片展示泳道切换、「新建会话」「新建 Worktree」「关联会话」操作与 ✓ Done 收口入口">
</p>

## 设计边界

- 人类主导流转：Agent 不在后台修改泳道、拆分或归档任务；开工、采纳 AI 建议与点击 `✓ Done` 均由人确认。
- 可见终端优先：手动启动与 `⚡` 定时派发均打开可见 Tern `Agent Pane`，可随时检视或介入。

## Markdown 事实源与定时派发

`tern-mdboard` 不维护私有任务数据库，本地 `.md` 文件是唯一事实源。插件支持 13 项 Obsidian Tasks Emoji 属性与 5 条泳道复选框（详见[语法参考](./docs/references/task-syntax.md)）：

- 外部可写可读：Obsidian、编辑器、脚本或快捷指令写入 `- [ ]` 任务行后，同步自动入板并补写 `🆔`。状态、完成日期（`✅`）、标签与会话 UUID 均留在纯文本中，便于脚本或 AI 直接读取，生成日报、周报与复盘。
- 内置定时任务：任务行支持 `⚡ [HH:MM]` 自动派发、受控 `🔁` 周期、`🤖 <model>` 模型指定，以及 `#tag` 仓库路由。按 `sync.scan_interval`（默认 `5m`，最小 `60s`）扫描到期后，插件在目标仓库拉起 `omp` `Agent Pane`，并自动提交正文提示词，可替代定时汇总、例行巡检等轻量 Bot：

```markdown
- [ ] 生成本周项目周报 ⏳ 2026-12-25 🔁 every week on Friday 🏁 delete ⚡ 17:00 🤖 slow #ops
    读取本周已完成的 Markdown 任务（[x] ✅），按项目汇总进展、阻塞项与下周计划，写入 reports/weekly.md
```

任务在可见终端内执行，便于查看与追问。确认结果后点击 `✓ Done`，同一次写回原地替换为下周五的新任务，保留提示词正文、模型与定时配置。

## 全局状态联动

同时运行多个 `omp` `Agent Pane` 时，任务泳道与 Agent 运行态同步反映在三个位置：

| 位置 | 联动信号 | 显示方式与交互 |
| :--- | :--- | :--- |
| 看板卡片左侧 3px 彩条 | 关联 `omp` Agent 实时运行态（多会话按紧急度取最高） | 红：等待输入（卡片微红提示） · 主色：工作中 · 绿：空闲 / 本轮完成 · 琥珀：`Review`（`[?]`）无活跃运行态时的待复核提示。点击会话按钮直达对应窗格，已退出可一键恢复。 |
| Tern 标签栏左侧彩条 | 关联任务的当前泳道（竖排标签栏呈左侧 3px 竖条，与右侧状态标错开） | 紫 `Backlog` · 黄 `Ready` · 蓝 `Doing` · 橙 `Review` · 绿 `Done`。**不会覆盖用户手动设置的标签颜色**。 |
| Tern 底部状态栏 | 当前聚焦的本地 `omp` `Agent Pane` 上下文 | 未关联任务（已有活跃会话）：显示「新建任务」「关联任务」<br>已关联任务：显示「编辑任务」「新建 Worktree」「完成任务」（创建与合并分支时显示进度） |

## 常见用法

### 先累积收件箱，再于看板整理开工

将来自 Obsidian、草稿或外部脚本的待办，集中写入收件箱（默认 `TASKS.md`）或扫描目录。打开看板后，可在优先级、标签与日期视图间切换，硬截止（今天与逾期）始终置顶，拖拽卡片即可调整优先级或标签。

待办较多时，点击工具栏「AI 排优先级」，可附一句排序偏好，由 `omp` 生成带理由的建议；**所有建议均须勾选确认才写回**。整理完毕后按需选中卡片：轻量任务点击「新建会话」，独立分支开发点击「新建 Worktree」，标题与正文草稿自动填入输入框。完成后点击 `✓ Done`，插件合并清理 Worktree 并关闭窗格，随后写回 `[x]` / `✅` 并执行周期续建（见[工作流参考](./docs/references/workflow.md)）。

### 先开启会话，再新建或关联任务

临时排障或探索性工作无需先建任务卡片。直接在项目目录或已有 Worktree 中启动 `omp` `Agent Pane`，确认需要追踪时，通过底部状态栏或命令面板操作：

- 新建任务：以当前会话标题头插写入收件箱，落入 `Doing` 并写回 `💬`（位于 Worktree 时自动附带 `🌿` 与匹配标签）。
- 关联任务：从当前看板未完成任务中选择目标，写回 `💬`、按需补标，并将 `Backlog` / `Ready` 推进至 `Doing`。

### 会话中途升级 Worktree 与多仓路由

- 中途迁入 Worktree：先在主仓库对话确认方案，准备修改代码时，在当前 `omp` 窗格点击「新建 Worktree」。插件创建独立分支，并将当前会话上下文迁入新目录继续执行。
- 单块看板管理多仓：在共享任务目录以 `#backend`、`#frontend` 区分项目，经 `.tern/mdboard.json` 的 `agent.tag_sessions` 映射至对应仓库与 `Tern Session`。从看板开工自动切换目标目录与会话；在任意仓库或 Worktree 中启动 `omp`，插件也能自动识别归属看板与标签，兼容 Worktrunk 默认路径、自定义模板与 `git worktree add`。

## 任务在 Markdown 中的流转

<p align="center">
  <img src="./assets/readme/workflow.svg" width="100%" alt="任务流转：Markdown 记录排期 → 拉起 omp 会话（Doing）→ Worktree 隔离开发 → 点击 ✓ Done 合并清理并按需续建">
</p>

看板内的拖拽、排期、会话关联与完成收口，均直接写回源 `.md` 文件：

```markdown
# 1. 新建任务：头插写入收件箱（默认 TASKS.md）
- [ ] 梳理首版发布清单 ➕ 2026-12-25 🆔 1

# 2. 启动 omp 会话并建 Worktree：推进至 Doing，写回会话与分支
- [/] 修复登录态刷新竞态 ⏫ 📅 2026-12-25 #auth 🆔 12
    💬 0195a1b2-xxxx-xxxx-xxxx-xxxxxxxxxxxx 🌿 feat/auth 修复登录态刷新竞态

# 3. 点击 ✓ Done：合并清理分支、关闭窗格，剥离 🌿 并写回 [x] 与 ✅
- [x] 修复登录态刷新竞态 ⏫ 📅 2026-12-25 ✅ 2026-12-25 #auth 🆔 12
    💬 0195a1b2-xxxx-xxxx-xxxx-xxxxxxxxxxxx 修复登录态刷新竞态
```

## 安装与快速开始

| 依赖 | 必需性 | 适用范围 |
| :--- | :---: | :--- |
| Tern（macOS / Linux / Windows 桌面端） | 必需 | 运行纯 Markdown 多维看板与全部命令（不含 iOS） |
| `omp` CLI | 可选 | 启动/关联 `Agent Session`、「AI 排优先级」、`⚡` 自动派发 |
| `wt`（Worktrunk CLI） | 可选 | 创建与合并清理独立 Git Worktree 分支 |
| Lune | 仅开发测试 | 运行本地单元测试与架构门禁 |

### 安装插件

通过 Tern CLI 从 GitHub 安装（升级时追加 `--force`）：

```sh
tern plugin install github.com/lumiarna/tern-mdboard
```

运行 `tern plugin list` 确认 `mdboard` 已加载。本地安装与软链接调试见下方折叠区块。

### 配置并打开看板

1. 在项目根目录打开 Tern 命令面板，执行 `MD Board: 打开看板`。
2. 首次打开自动弹出配置浮层：收件箱默认 `TASKS.md`，扫描路径可留空，保存即生成 `.tern/mdboard.json` 并完成首次同步。
3. 已配置项目可点击工具栏齿轮图标（「配置」），随时调整任务源、标签过滤、Agent 路由与维护项。

> 注意：插件仅读取当前工作目录下的 `.tern/mdboard.json`，**不会向父目录回溯**。单项目与多项目配置见[新手使用指南第 6 节](./docs/getting-started.md#6-两种典型配置范式)。

<details>
<summary><strong>本地开发、软链接调试与测试（点击展开）</strong></summary>

本地克隆仓库后，可从父目录或替换为实际克隆路径安装；开发调试推荐软链接加载：

```sh
# 本地安装（./tern-mdboard 指向本地克隆目录）
tern plugin install ./tern-mdboard

# 开发调试用软链接
tern plugin link ./tern-mdboard
```

本地测试基于 [Lune](https://lune-org.github.io/docs) 运行（零 Tern 宿主依赖，包含 COLA 架构门禁）：

```sh
# 全部单测与架构门禁
lune run tests/run_all.luau

# 单个测试文件（不含 .luau 后缀）
lune run tests/run_one.luau board_test
```

</details>

## 文档导航

- 新手从零上手与排查：[docs/getting-started.md](./docs/getting-started.md)
- 领域术语表：[GLOSSARY.md](./GLOSSARY.md)
- Markdown 任务语法矩阵与扩展规范：[docs/references/task-syntax.md](./docs/references/task-syntax.md)
- 泳道状态机、命令入口、冲突恢复与清理契约：[docs/references/workflow.md](./docs/references/workflow.md)
- 系统架构、COLA 分层与扩展契约：[ARCHITECTURE.md](./ARCHITECTURE.md)

## 许可证

本项目采用 [MIT License](./LICENSE) 开源。
