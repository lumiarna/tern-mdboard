<p align="right"><strong>English</strong> | <a href="./README.zh-CN.md">简体中文</a></p>

`tern-mdboard` (`MD Board`) is a native Luau Markdown task board plugin for [Tern](https://stencil.so/tern) users. It reads and writes local `.md` files directly (Obsidian Tasks compatible), connecting task planning, [omp](https://omp.sh) agent sessions, and Git worktree landing within the terminal.

> Note: The in-Tern plugin UI and detailed reference guides under `docs/` are currently in Simplified Chinese.

## Board Preview

<p align="center">
  <img src="./assets/readme/board-overview.png" width="100%" alt="tern-mdboard priority view showing left live agent status stripes, deadlines, dates, tags, recurrence rules, linked omp sessions, Git worktree branches, and one-click Done landing">
</p>

## Design Boundaries

- Human-driven transitions: agents never alter lanes, split cards, or archive tasks in the background; dispatch, AI suggestion approval, and `✓ Done` landing require human confirmation.
- Visible terminal panes: both manual launches and `⚡` auto-dispatch open visible Tern `Agent Pane`s that can be inspected or interrupted at any time.

## Plain Markdown Source & Scheduled Dispatch

`tern-mdboard` maintains no private task database; local `.md` files are the single source of truth. It supports 13 Obsidian Tasks emoji properties and 5 checkbox lanes (see [task-syntax.md](./docs/references/task-syntax.md)):

- Open external read/write: append `- [ ]` task lines from Obsidian, editors, shell scripts, or Shortcuts; syncing imports them and assigns a `🆔`. Status, completion dates (`✅`), `#tags`, and session UUIDs remain in plain text for scripts or LLMs to read directly into daily standups, weekly reports, and retrospectives.
- Built-in scheduled dispatch: combine `⚡ [HH:MM]` auto-dispatch, controlled `🔁` recurrence, `🤖 <model>` overrides, and `#tag` repository routing on a task line. Evaluated on `sync.scan_interval` (default `5m`, minimum `60s`), due tasks spawn a visible `omp` `Agent Pane` in the target repo and submit the indented prompt automatically, replacing lightweight bots for recurring reports or routine checks:

```markdown
- [ ] Generate weekly project report ⏳ 2026-12-25 🔁 every week on Friday 🏁 delete ⚡ 17:00 🤖 slow #ops
    Read completed Markdown tasks ([x] ✅) from this week across repos, summarize progress, blockers, and next week's focus into reports/weekly.md
```

Output runs in a visible terminal pane for direct inspection or follow-up. Clicking `✓ Done` replaces the block in place with next Friday's occurrence, preserving the prompt body, model, and schedule.

## Live Status Indicators

When running multiple `omp` `Agent Pane`s concurrently, task lane and agent runtime state stay synchronized across three surfaces:

| Surface | Synced Signal | Display & Actions |
| :--- | :--- | :--- |
| Board card left 3px stripe | Real-time `omp` agent state (highest urgency wins across multiple sessions) | Red: waiting for input (card tinted red) · Accent: working · Green: idle / turn finished · Amber: fallback for `Review` (`[?]`) cards without an active runtime state. Click a session button to focus its pane or reopen if exited. |
| Tern tab bar left stripe | Linked task lane (rendered as a 3px left stripe in vertical tabs, separated from right-side status icons) | Purple `Backlog` · Yellow `Ready` · Blue `Doing` · Orange `Review` · Green `Done`. **Never overwrites manually assigned tab colors**. |
| Tern bottom status bar | Focused local `omp` `Agent Pane` context | Unlinked pane (with a persisted session): New Task, Link Task<br>Linked pane: Edit Task, New Worktree, Complete Task (with live progress during worktree creation or merge) |

## Common Workflows

### Triage an Inbox, Then Launch Sessions or Worktrees

Collect tasks from Obsidian, drafts, or scripts into your inbox file (default `TASKS.md`) or scanned directories. Switch between Priority, Tag, and Date views on the board; hard deadlines (today and overdue) remain pinned, and dragging cards updates priority or tags.

For large backlogs, click AI Prioritize (with an optional preference note) to generate reasoned suggestions via `omp`; **changes write back only after you check and confirm**. Select cards to launch New Session for lightweight tasks or New Worktree for isolated branch work, with title and notes prefilled in the composer. Clicking `✓ Done` merges and cleans up the worktree, closes the pane, writes `[x]` / `✅`, and handles recurrence (see [workflow.md](./docs/references/workflow.md)).

### Start a Session First, Then Create or Link a Task

Ad-hoc troubleshooting or exploration requires no upfront card. Start an `omp` `Agent Pane` in your repo or an existing worktree, then attach it via the bottom status bar or command palette:

- New Task: prepends a task to your inbox using the session title, sets `Doing`, and writes `💬` (plus `🌿` and matching `#tag` in a worktree).
- Link Task: binds the live session to an existing undone board task, writes `💬`, auto-tags when unambiguous, and advances `Backlog` / `Ready` to `Doing`.

### Mid-Flight Worktree Upgrade & Multi-Repo Routing

- Upgrade to a worktree mid-session: explore in the main repository first, then click New Worktree in the active `omp` pane when ready to edit code. `tern-mdboard` creates the branch and migrates the live conversation context into the new worktree.
- Single board across repositories: tag tasks with `#backend`, `#frontend`, etc., in a shared notes directory and map each tag to its repository and `Tern Session` via `agent.tag_sessions` in `.tern/mdboard.json`. Launching from the board switches to the target repo/session automatically; opening `omp` in any repo or worktree detects its board and tag automatically (compatible with Worktrunk defaults, custom templates, and `git worktree add`).

## Task Flow in Plain Markdown

Board drags, scheduling, session links, and completion write directly back to your `.md` source files:

```markdown
# 1. Create a task (prepended to inbox, default TASKS.md)
- [ ] Prepare initial release checklist ➕ 2026-12-25 🆔 1

# 2. Launch an omp session & worktree (moves to Doing, records session & branch)
- [/] Fix auth token refresh race ⏫ 📅 2026-12-25 #auth 🆔 12
    💬 0195a1b2-xxxx-xxxx-xxxx-xxxxxxxxxxxx 🌿 feat/auth Fix auth token refresh race

# 3. Click ✓ Done (merges & cleans up worktree, closes pane, strips 🌿, writes [x] & ✅)
- [x] Fix auth token refresh race ⏫ 📅 2026-12-25 ✅ 2026-12-25 #auth 🆔 12
    💬 0195a1b2-xxxx-xxxx-xxxx-xxxxxxxxxxxx Fix auth token refresh race
```

## Requirements & Installation

| Dependency | Required | Scope |
| :--- | :---: | :--- |
| Tern Desktop (macOS / Linux / Windows) | Yes | Native multi-view Markdown board and all commands (desktop only, not iOS) |
| `omp` CLI | Optional | Starting/linking agent sessions, AI prioritization, `⚡` auto-dispatch |
| `wt` (Worktrunk CLI) | Optional | Creating and serially merging/cleaning up Git worktree branches |
| [Lune](https://lune-org.github.io/docs) | Dev only | Running the offline unit test suite and architecture invariants |

### Install via Tern CLI

```sh
tern plugin install github.com/lumiarna/tern-mdboard
```

Run `tern plugin list` to verify `mdboard` is loaded. To upgrade later, re-run with `--force`.

### Configure & Open a Board

1. Open a terminal pane in your project root and run `MD Board: 打开看板` from the Tern command palette.
2. On first open, a visual configuration overlay pops up with `TASKS.md` as the default inbox. Save it to generate `.tern/mdboard.json` and run the initial sync.
3. Click the gear icon on the board toolbar anytime to edit scan paths, tag filters, `#tag` agent routing, or maintenance options.

> Note: `tern-mdboard` **only checks `.tern/mdboard.json` in the current working directory and does not walk up parent directories**.

<details>
<summary><strong>Local Development, Linking & Tests</strong></summary>

```sh
# Install from a local clone
tern plugin install ./tern-mdboard

# Or link for live development
tern plugin link ./tern-mdboard
```

Run the offline Lune test suite (zero Tern host dependency, includes COLA architecture checks):

```sh
# Full test suite
lune run tests/run_all.luau

# Single test file (without .luau suffix)
lune run tests/run_one.luau board_test
```

</details>

## Documentation (Chinese)

- Getting Started & Configuration Patterns: [docs/getting-started.md](./docs/getting-started.md)
- Glossary: [GLOSSARY.md](./GLOSSARY.md)
- Markdown Task Syntax & Extensions: [docs/references/task-syntax.md](./docs/references/task-syntax.md)
- Lane State Machine, Commands & Cleanup Contracts: [docs/references/workflow.md](./docs/references/workflow.md)
- Architecture & COLA Layering: [ARCHITECTURE.md](./ARCHITECTURE.md)

## License

Released under the [MIT License](./LICENSE).
