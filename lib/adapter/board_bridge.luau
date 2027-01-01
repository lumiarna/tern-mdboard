--!strict
-- Layer 4: Window 侧看板桥接器（`lib/adapter/board_bridge.luau`）。
-- 职责收窄为仅处理依赖 Window 终端上下文的操作：
-- 1. `MDBoard: 打开看板` 标签页聚焦/创建与定向命令推送（`select_card` / `open_editor`）；
-- 2. 实时 Agent 窗格状态发布到 `tern.kv`；
-- 3. `tern-mdboard://board?...` 动作路由（`toast`、`sync`、`add-task`、`pick-session-link`、`open-session`、`start-session`、`start-worktree`、`complete-task`）。
-- 纯卡片数据写回（标题/泳道/优先级/日期/标签/备注/AI 批量/删卡）已在同 Host VM 内由看板 Block 直调 `sync_host`，不经 Window 绕环。

local cmd_ports = require("../app/cmd_ports")
local cmd_session = require("../app/cmd_session")
local cmd_worktree_create = require("../app/cmd_worktree_create")
local cmd_worktree_merge = require("../app/cmd_worktree_merge")
local const = require("../domain/const")
local path_util = require("../domain/path_util")
local state = require("../domain/state")
local status = require("../domain/status")
local sync_client = require("./sync_client")
local text = require("../domain/text")

local board_bridge = {}

type EditorAnchorPair = {
	anchor_pane: number,
	pid: string,
}

local last_published_agent_sig: string? = nil
local board_cmd_instance_id = string.format("%x-%x", os.time(), math.random(0, 0xFFFFFF))
local board_cmd_seq = 0
local project_sync_handler: ((WindowCx, state.ProjectState) -> ())? = nil
local editor_pair_by_pane: { [number]: EditorAnchorPair } = {}

function board_bridge.set_project_sync_handler(handler: ((WindowCx, state.ProjectState) -> ())?)
	project_sync_handler = handler
end

-- ============================================================================
-- 1. 定向命令下发（`select_card` / `open_editor`）与 URL 解析
-- ============================================================================

function board_bridge.push_board_cmd(
	cx: WindowCx?,
	pid: string,
	cmd: { op: string, id_key: string?, target_pane: number? }
): boolean
	if pid == "" or cmd.op == "" then
		return false
	end
	local raw_id = if type(cmd.id_key) == "string" then cmd.id_key else ""
	if cmd.op ~= "close_editor" and raw_id == "" then
		return false
	end
	board_cmd_seq += 1
	local host = cmd_ports.host()
	local wall_ms = if type(host.wall_now_ms) == "function" then host.wall_now_ms() else (os.time() * 1000)
	local msg: { [string]: any } = {
		kind = const.BOARD_CMD_KIND,
		pid = pid,
		op = cmd.op,
		id_key = raw_id:lower(),
		target_pane = cmd.target_pane,
		cmd_id = board_cmd_instance_id .. ":" .. tostring(board_cmd_seq),
		issued_wall_ms = wall_ms,
	}
	cmd_ports.fs().kv_upsert_bounded(const.KV_BOARD_CMD, pid, msg, 24)
	if cx ~= nil and (cx :: any).hosts ~= nil then
		local send_fn = ((cx :: any).hosts :: any).send
		if type(send_fn) == "function" then
			local ok_s = pcall(function()
				send_fn((cx :: any).hosts, "local", msg)
			end)
			if ok_s then
				return true
			end
		end
	end
	return false
end

function board_bridge.parse_link_url(url: string): { [string]: string }?
	if type(url) ~= "string" then
		return nil
	end
	if url:sub(1, #const.BOARD_LINK_PREFIX) ~= const.BOARD_LINK_PREFIX then
		return nil
	end
	local query = url:sub(#const.BOARD_LINK_PREFIX + 1)
	local params: { [string]: string } = {}
	for pair in query:gmatch("[^&]+") do
		local k, v = pair:match("^([^=]+)=(.*)$")
		if k then
			params[text.url_decode(k)] = text.url_decode(v or "")
		end
	end
	return params
end

-- ============================================================================
-- 2. 实时 Agent 状态发布到 KV
-- ============================================================================

local function read_live_agent_pane_states(
	cx: WindowCx?,
	override_pane: number?,
	override_state: string?
): { [number]: string }
	local pane_state: { [number]: string } = {}
	if cx ~= nil and (cx :: any).agents ~= nil and (cx :: any).agents.list ~= nil then
		local ok, agent_list = pcall(function()
			return cx.agents:list()
		end)
		if ok and type(agent_list) == "table" then
			for _, ag in ipairs(agent_list) do
				if type(ag) == "table" and type(ag.pane) == "number" and type(ag.state) == "string" then
					pane_state[ag.pane] = ag.state
				end
			end
		end
	end
	if type(override_pane) == "number" and type(override_state) == "string" and override_state ~= "" then
		pane_state[override_pane] = override_state
	end
	return pane_state
end

local function read_alive_pane_set(cx: WindowCx?): { [number]: boolean }?
	if not (cx ~= nil and (cx :: any).session ~= nil and (cx :: any).session.panes ~= nil) then
		return nil
	end
	local ok_p, plist = pcall(function()
		return cx.session:panes()
	end)
	if not (ok_p and type(plist) == "table") then
		return nil
	end
	local set: { [number]: boolean } = {}
	for _, p in ipairs(plist) do
		if type(p) == "table" and type(p.pane) == "number" then
			set[p.pane] = true
		end
	end
	return set
end

local function collect_session_bindings(
	alive_panes: { [number]: boolean }?,
	pane_state: { [number]: string }
): { { pane: number, sid: string } }
	local bindings: { { pane: number, sid: string } } = {}
	local seen_pair: { [string]: boolean } = {}
	local function add_binding(pane_id: number, sid_raw: string?)
		if type(pane_id) ~= "number" or type(sid_raw) ~= "string" or sid_raw == "" then
			return
		end
		if alive_panes ~= nil and not alive_panes[pane_id] and pane_state[pane_id] == nil then
			return
		end
		local sid_l = sid_raw:lower()
		local pk = tostring(pane_id) .. ":" .. sid_l
		if not seen_pair[pk] then
			seen_pair[pk] = true
			table.insert(bindings, { pane = pane_id, sid = sid_l })
		end
	end

	local panes = cmd_ports.host().panes
	for pane_id, sid_lower in pairs(panes.pane_session_ids) do
		add_binding(pane_id, sid_lower)
	end
	for sid_lower, pane_id in pairs(panes.live_panes) do
		add_binding(pane_id, sid_lower)
	end
	return bindings
end

function board_bridge.publish_agent_states(
	cx: WindowCx?,
	kv_set: ((string, any) -> ())?,
	override_pane: number?,
	override_state: string?
)
	local set_fn = kv_set or cmd_ports.fs().kv_set
	if not set_fn then
		return
	end

	local pane_state = read_live_agent_pane_states(cx, override_pane, override_state)
	local alive_panes = read_alive_pane_set(cx)
	local bindings = collect_session_bindings(alive_panes, pane_state)

	local payload: { [string]: any } = {}
	for _, b in ipairs(bindings) do
		local st_str = pane_state[b.pane] or "idle"
		local prev = payload[b.sid]
		if prev == nil or const.agent_state_urgency(st_str) > const.agent_state_urgency(prev.state) then
			payload[b.sid] = {
				pane = b.pane,
				session_id = b.sid,
				state = st_str,
			}
		end
	end

	local sig_parts: { string } = {}
	for sid_lower, entry in pairs(payload) do
		table.insert(sig_parts, sid_lower .. "=" .. tostring(entry.state) .. ":" .. tostring(entry.pane))
	end
	table.sort(sig_parts)
	local sig = table.concat(sig_parts, "|")
	if kv_set == nil and sig == last_published_agent_sig then
		return
	end
	if kv_set == nil then
		last_published_agent_sig = sig
	end
	pcall(set_fn, const.KV_BOARD_AGENT_STATE, payload)
end

-- ============================================================================
-- 3. 看板标签页聚焦或打开
-- ============================================================================

local function collect_current_session_tabs(cx: WindowCx): { [number]: boolean }?
	local ok_f, focused_before = pcall(function()
		return cx.session:focused()
	end)
	local tab_before: number? = nil
	if ok_f and focused_before ~= nil then
		local ok_t, tid = pcall(function()
			return cx.session:tab_of(focused_before)
		end)
		if ok_t and type(tid) == "number" then
			tab_before = tid
		end
	end
	local ok_s, sessions = pcall(function()
		return cx.session:sessions()
	end)
	if not (ok_s and type(sessions) == "table") then
		return nil
	end

	for _, s in ipairs(sessions) do
		if type(s) == "table" and type(s.tabs) == "table" then
			local matched = (tab_before == nil and s.current == true)
			if tab_before ~= nil then
				for _, tid in ipairs(s.tabs) do
					if tid == tab_before then
						matched = true
						break
					end
				end
			end
			if matched then
				local tab_set: { [number]: boolean } = {}
				for _, tid in ipairs(s.tabs) do
					tab_set[tid] = true
				end
				return tab_set
			end
		end
	end
	return nil
end

local function find_existing_board_pane(cx: WindowCx, project_pid: string, project_root: string): number?
	local ok_panes, panes = pcall(function()
		return cx.session:panes()
	end)
	if not (ok_panes and type(panes) == "table") then
		return nil
	end

	local session_tabs = collect_current_session_tabs(cx)
	local pane_pids = cmd_ports.host().read_board_pane_pids()
	for _, p in ipairs(panes) do
		if
			type(p) == "table"
			and (session_tabs == nil or (p.tab ~= nil and session_tabs[p.tab] == true))
			and status.is_project_board_pane(p :: any, project_pid, project_root, pane_pids)
		then
			return p.pane
		end
	end
	return nil
end

function board_bridge.open_board_for_root(
	cx: WindowCx,
	root: string,
	initial_cmd: { op: string, id_key: string }?,
	pid_override: string?
)
	local norm_root = path_util.normalize(root)
	local existing_proj = state.projects_by_root[norm_root]
	local pid = if type(pid_override) == "string" and pid_override ~= ""
		then pid_override
		elseif existing_proj ~= nil then existing_proj.cfg.pid
		else path_util.compute_pid(norm_root)
	board_bridge.publish_agent_states(cx)
	local existing = find_existing_board_pane(cx, pid, norm_root)
	if existing ~= nil then
		cx.layout:focus(existing)
		if initial_cmd ~= nil then
			board_bridge.push_board_cmd(cx, pid, initial_cmd)
		end
		return
	end

	if initial_cmd ~= nil then
		board_bridge.push_board_cmd(cx, pid, initial_cmd)
	end
	local opened = cx:new_block(const.BOARD_BLOCK_KIND, { norm_root }, "tab")
	if opened == nil then
		cx:toast("error", "打开看板失败", "请运行 Reload plugins 并检查 tern plugin list。")
	end
end

function board_bridge.open_board_in_tab(
	cx: WindowCx,
	proj: state.ProjectState,
	initial_cmd: { op: string, id_key: string }?
)
	board_bridge.open_board_for_root(cx, proj.cfg.root, initial_cmd, proj.cfg.pid)
end

local function resolve_pane_tab(cx: WindowCx, pane_id: number?): number?
	if type(pane_id) ~= "number" then
		return nil
	end
	local ok_t, tid = pcall(function()
		return cx.session:tab_of(pane_id)
	end)
	if ok_t and type(tid) == "number" then
		return tid
	end
	return nil
end

local function find_existing_editor_pane_in_tab(
	cx: WindowCx,
	project_pid: string,
	project_root: string,
	target_tab: number?
): number?
	local ok_panes, panes = pcall(function()
		return cx.session:panes()
	end)
	if not (ok_panes and type(panes) == "table") then
		return nil
	end
	local pane_pids = cmd_ports.host().read_board_pane_pids()
	for _, p in ipairs(panes) do
		if
			type(p) == "table"
			and p.tab == target_tab
			and status.is_project_editor_pane(p :: any, project_pid, project_root, pane_pids)
		then
			return p.pane
		end
	end
	return nil
end

-- 在目标会话窗格右侧分屏打开独立任务编辑 Block（`mdboard.editor`），不跳转到看板标签页。
-- 仅当目标 Tab 已存在同项目的编辑窗格时才复用聚焦并切换目标任务；跨项目或无法识别归属时直接新开。
function board_bridge.open_editor_beside(
	cx: WindowCx,
	proj: state.ProjectState,
	id_key: string,
	target_pane: number?
)
	local norm_root = path_util.normalize(proj.cfg.root)
	local norm_id = id_key:lower()
	board_bridge.publish_agent_states(cx)

	local anchor_pane = target_pane
	local anchor_tab = resolve_pane_tab(cx, anchor_pane)
	local valid_target_pane = if type(target_pane) == "number" and anchor_tab ~= nil then target_pane else nil
	if anchor_tab == nil then
		local ok_f, focused_id = pcall(function()
			return cx.session:focused()
		end)
		if ok_f and type(focused_id) == "number" then
			anchor_pane = focused_id
			anchor_tab = resolve_pane_tab(cx, focused_id)
		end
	end

	local existing = find_existing_editor_pane_in_tab(cx, proj.cfg.pid, norm_root, anchor_tab)
	if existing ~= nil then
		if type(anchor_pane) == "number" and anchor_pane ~= existing then
			editor_pair_by_pane[existing] = { anchor_pane = anchor_pane, pid = proj.cfg.pid }
		end
		cx.layout:focus(existing)
		board_bridge.push_board_cmd(cx, proj.cfg.pid, {
			op = "open_editor",
			id_key = norm_id,
			target_pane = existing,
		})
		return
	end

	local opts: { [string]: any } = { ratio = 0.32 }
	if valid_target_pane ~= nil then
		opts.target = valid_target_pane
	end
	local opened = cx:new_block(const.EDITOR_BLOCK_KIND, { norm_root, norm_id }, "beside", opts)
	if opened == nil then
		cx:toast("error", "打开任务编辑器失败", "请运行 Reload plugins 并检查 tern plugin list。")
	elseif type(opened) == "number" and type(anchor_pane) == "number" and anchor_pane ~= opened then
		editor_pair_by_pane[opened] = { anchor_pane = anchor_pane, pid = proj.cfg.pid }
	end
end

function board_bridge.register_editor_pair(editor_pane: number, anchor_pane: number, pid: string)
	if editor_pane == anchor_pane or pid == "" then
		return
	end
	editor_pair_by_pane[editor_pane] = { anchor_pane = anchor_pane, pid = pid }
end

function board_bridge.forget_editor_pair(pane_id: number)
	editor_pair_by_pane[pane_id] = nil
	for ed_pane, pair in pairs(editor_pair_by_pane) do
		if pair.anchor_pane == pane_id then
			editor_pair_by_pane[ed_pane] = nil
		end
	end
end

-- 仅当焦点直接从“已配对的独立任务编辑窗格”回到其“来源 Agent 会话窗格”（且两者仍在同一 Tab）时，
-- 自动刷写并关闭该编辑窗格；切 Tab、打开新分屏或聚焦无关窗格均不误关。
function board_bridge.close_paired_editor_on_focus_return(
	cx: WindowCx,
	prev_pane: number?,
	focused_pane: number,
	tab_id: number?
): boolean
	if type(prev_pane) ~= "number" or prev_pane == focused_pane then
		return false
	end
	local pair = editor_pair_by_pane[prev_pane]
	if pair == nil or pair.anchor_pane ~= focused_pane then
		return false
	end
	local target_tab = if type(tab_id) == "number" and tab_id > 0
		then tab_id
		else resolve_pane_tab(cx, focused_pane)
	if target_tab == nil then
		return false
	end
	local ok_panes, panes = pcall(function()
		return cx.session:panes()
	end)
	if not (ok_panes and type(panes) == "table") then
		return false
	end
	local editor_live_in_tab = false
	local anchor_live_in_tab = false
	for _, p in ipairs(panes) do
		if type(p) == "table" and p.tab == target_tab and type(p.pane) == "number" then
			if p.pane == prev_pane and status.is_editor_pane(p :: any) then
				editor_live_in_tab = true
			elseif p.pane == focused_pane then
				anchor_live_in_tab = true
			end
		end
	end
	if not (editor_live_in_tab and anchor_live_in_tab) then
		if not editor_live_in_tab then
			editor_pair_by_pane[prev_pane] = nil
		end
		return false
	end
	editor_pair_by_pane[prev_pane] = nil
	board_bridge.push_board_cmd(cx, pair.pid, {
		op = "close_editor",
		target_pane = prev_pane,
	})
	return true
end

-- ============================================================================
-- 4. `tern-mdboard://board?...` 动作路由分发（仅 Window 侧终端交互动作）
-- ============================================================================

local function resolve_project_for_params(params: { [string]: string }): state.ProjectState?
	local hooks = cmd_ports.host().get_hooks()
	local function refresh_or_keep(existing: state.ProjectState): state.ProjectState
		if hooks then
			local refreshed, _ = hooks.register_or_refresh_project(existing.cfg.root)
			if refreshed then
				return refreshed
			end
		end
		return existing
	end

	local pid = params.pid
	if pid and pid ~= "" and state.projects_by_pid[pid] then
		return refresh_or_keep(state.projects_by_pid[pid])
	end
	local root = params.root
	if root and root ~= "" then
		local norm = path_util.normalize(root)
		if state.projects_by_root[norm] then
			return refresh_or_keep(state.projects_by_root[norm])
		end
		if hooks then
			local reg, _ = hooks.register_or_refresh_project(norm)
			if reg then
				return reg
			end
		end
	end
	return nil
end

type CardOpHandler = (
	cx: WindowCx,
	proj: state.ProjectState,
	id_key: string,
	snap: cmd_ports.CardSnapshot,
	params: { [string]: string }
) -> ()

local CARD_OP_HANDLERS: { [string]: CardOpHandler } = {
	["open-session"] = function(cx, proj, id_key, snap, params)
		local target_sid = if type(params.sid) == "string" and params.sid ~= "" then params.sid else nil
		cmd_session.open_session_for_card(cx, proj, id_key, snap, target_sid)
		board_bridge.publish_agent_states(cx)
	end,
	["start-session"] = function(cx, proj, id_key, snap)
		cmd_session.start_session_for_card(cx, proj, id_key, snap, function(ok: boolean, done_cx: WindowCx?)
			local eff_cx = done_cx or cx
			if ok then
				board_bridge.publish_agent_states(eff_cx)
			end
			board_bridge.push_board_cmd(eff_cx, proj.cfg.pid, {
				op = "start_session_done",
				id_key = id_key,
			})
		end)
	end,
	["start-worktree"] = function(cx, proj, id_key, snap)
		cmd_worktree_create.start_worktree_for_card(cx, proj, id_key, snap)
		board_bridge.publish_agent_states(cx)
	end,
	["complete-task"] = function(cx, proj, id_key, snap)
		cmd_worktree_merge.complete_task_for_card(cx, proj, id_key, snap)
	end,
	["pick-session-link"] = function(cx, proj, id_key, snap)
		cmd_session.prompt_and_pick_omp_session(
			cx,
			proj,
			snap.tags,
			nil,
			function(sid: string, stitle: string?, pick_cx: WindowCx, wt_branch: string?)
				local work_cx = pick_cx or cx
				sync_client.mutate_card(proj, id_key, {
					advance_to_doing = true,
					enforce_unique_session_id = true,
					session_link_upsert = {
						session_id = sid,
						title = stitle,
						worktree_branch = wt_branch,
					},
				}, work_cx, function(ok_m, err_m, done_cx)
					local eff_cx = done_cx or work_cx
					if not ok_m then
						eff_cx:toast("error", "关联会话失败", tostring(err_m))
					else
						board_bridge.publish_agent_states(eff_cx)
						eff_cx:toast("success", "已关联会话", stitle or sid:sub(1, 8))
					end
				end)
			end
		)
	end,
}

function board_bridge.handle_link(link: LinkRequest, cx: WindowCx): RouteDecision?
	local params = board_bridge.parse_link_url(link.url)
	if not params then
		return nil
	end

	local op = params.op or ""
	if op == "toast" then
		local level = params.level
		if level ~= "info" and level ~= "success" and level ~= "warning" and level ~= "error" then
			level = "info"
		end
		local title = params.title or ""
		local body = params.body or ""
		if title ~= "" then
			cx:toast(level :: any, title, body)
		end
		return { handled = true }
	end

	local proj = resolve_project_for_params(params)
	if not proj then
		if op == "start-session" and type(params.pid) == "string" and params.pid ~= "" and type(params.id) == "string" and params.id ~= "" then
			board_bridge.push_board_cmd(cx, params.pid, {
				op = "start_session_done",
				id_key = params.id,
			})
		end
		if op == "sync" and type(params.root) == "string" and params.root ~= "" then
			cx:toast(
				"error",
				"未找到 .tern/mdboard.json",
				"请在 " .. path_util.config_in_cwd(params.root) .. " 中配置 sync.inbox_path（可选 sync.scan_paths）。"
			)
		else
			cx:toast("error", "未找到看板项目", params.root or params.pid or "")
		end
		return { handled = true }
	end

	if op == "sync" then
		if project_sync_handler ~= nil then
			project_sync_handler(cx, proj)
		else
			local hooks = cmd_ports.host().get_hooks()
			if hooks then
				hooks.run_project_scan(proj, cx, nil)
			end
		end
		return { handled = true }
	end

	if op == "add-task" then
		cmd_session.run_add_task_for_project(cx, proj)
		return { handled = true }
	end

	local id_key = if type(params.id) == "string" and params.id ~= "" then params.id:lower() else nil
	if not id_key then
		return { handled = true }
	end

	local handler = CARD_OP_HANDLERS[op]
	if handler ~= nil then
		cmd_ports.host().resolve_card_snapshot_by_id_async(proj, id_key, cx, function(norm_key, snap, _src, next_cx)
			local active_cx = next_cx or cx
			if not norm_key or not snap then
				if op == "start-session" then
					board_bridge.push_board_cmd(active_cx, proj.cfg.pid, {
						op = "start_session_done",
						id_key = id_key,
					})
				end
				active_cx:toast("error", "未找到任务", id_key:upper())
				return
			end
			handler(active_cx, proj, norm_key, snap, params)
		end)
	end

	return { handled = true }
end

return board_bridge
