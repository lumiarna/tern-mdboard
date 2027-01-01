--!strict
-- 仅供离线 Lune 单测 harness（`tests/run_one.luau`）使用：装配 Host-only 同步引擎并注册离线 RpcTransportFn。

local config = require("../lib/domain/config")
local paths = require("../lib/infra/fs/paths")
local scanner = require("../lib/app/scanner")
local source_sync = require("../lib/app/source_sync")
local store = require("../lib/infra/fs/store")
local sync_client = require("../lib/adapter/sync_client")
local system = require("../lib/infra/platform/system")

local local_sync_fallback = {}

local function warn_log(msg: string)
	if tern and tern.log and tern.log.warn then tern.log.warn(msg) end
end

local function offline_transport(cx: WindowCx?, payload: { [string]: any }, on_reply: (any?, string?, WindowCx?) -> ()): boolean
	local op, proj = payload.op, payload._proj
	if op == "sync_now" then
		scanner.run(proj, cx, function(res, done_cx)
			on_reply({ ok = true, source_files_updated = res.source_files_updated, errors = res.errors, src_map = res.src_map, conflicts = res.conflicts, invalidated = res.invalidated, scan_incomplete = res.scan_incomplete }, nil, done_cx)
		end)
	elseif op == "mutate_card" then
		local ok, err = source_sync.mutate_card(proj, payload.id_key, payload.patch, cx)
		on_reply({ ok = ok, err = err }, nil, cx)
	elseif op == "create_card" then
		local ok, err, card, evicted = source_sync.create_card(proj, payload.spec, cx)
		on_reply({ ok = ok, err = err, src_task = card, evicted = evicted }, nil, cx)
	elseif op == "list_linkable_tasks" then
		local can_scan = config.can_scan(proj.cfg)
		on_reply({ ok = true, tasks = if can_scan then source_sync.list_linkable_tasks(proj, payload.base_cwd) else {}, has_scanned = proj.has_scanned == true, can_scan = can_scan, scan_paths_error = proj.cfg.scan_paths_error, config_error = proj.cfg.config_error }, nil, cx)
	elseif op == "get_card_detail" then
		on_reply({ ok = true, src_task = proj.src_map[(payload.id_key :: string):lower()] }, nil, cx)
	elseif op == "complete_card" then
		on_reply(source_sync.complete_card(proj, payload.id_key, payload.opts, cx), nil, cx)
	elseif op == "resolve_conflicts" then
		source_sync.resolve_duplicate_conflicts_async(proj, payload.conflicts, cx, function(fix_res, next_cx)
			on_reply({ ok = true, fix_res = fix_res }, nil, next_cx)
		end)
	else
		return false
	end
	return true
end

function local_sync_fallback.install()
	local sys = system.from_host()
	local timer_fn = function(ms: number, fn: (WindowCx?) -> ()) tern.timer(ms, fn) end
	source_sync.set_runtime({
		now_ms = function() return tern.now() end,
		timer = timer_fn,
		warn = warn_log,
		file_exists = function(p) local ok, ex = pcall(tern.fs.exists, p); return ok and ex == true end,
		is_existing_dir = paths.is_existing_dir,
		read_file = store.read_text,
		write_markdown = store.write_text_existing_parent,
		toast = function(l, t, d, cx) if cx then pcall(function() cx:toast(l, t, d) end) end end,
	})
	scanner.set_runtime({
		now_ms = function() return tern.now() end,
		timer = timer_fn,
		fs_exists = function(p) return tern.fs.exists(p) end,
		fs_list = function(p) return tern.fs.list(p) end,
		read_file = store.read_text,
		warn = warn_log,
		case_insensitive_fs = sys.case_insensitive_fs,
		on_state_changed = function() if tern and tern.chrome and tern.chrome.refresh then pcall(tern.chrome.refresh) end end,
	})
	sync_client.set_offline_transport(offline_transport)
end

return local_sync_fallback
