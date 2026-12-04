-- Docker TUI: live stats on top, containers with status pills and load bars,
-- a CPU chart and streaming logs of the selected container. Pressing a
-- container (<CR> or a click) opens a popup of its actions over a dimmed
-- screen. `opts.real` reads `docker ps`; the stats are sample data.
--
-- Keys: j / k select, <CR> actions, r restart, s stop, f logs fullscreen,
-- <Esc> leave it; in the popup j / k, <CR> or the action's letter, q close.
local m = require("markup")
local T = require("demos.theme")
local ic = T.ic

local M = {}

local DEMO = {
	{
		name = "api",
		image = "node:20-alpine",
		state = "running",
		ports = "3000→3000",
		cpu = 0.34,
		mem = 182,
		color = "blue",
	},
	{
		name = "postgres",
		image = "postgres:16",
		state = "running",
		ports = "5432→5432",
		cpu = 0.12,
		mem = 96,
		color = "sapphire",
	},
	{
		name = "redis",
		image = "redis:7-alpine",
		state = "running",
		ports = "6379→6379",
		cpu = 0.05,
		mem = 14,
		color = "red",
	},
	{
		name = "worker",
		image = "python:3.12-slim",
		state = "running",
		ports = "",
		cpu = 0.58,
		mem = 240,
		color = "peach",
	},
	{
		name = "nginx",
		image = "nginx:1.27",
		state = "running",
		ports = "80→8080",
		cpu = 0.03,
		mem = 9,
		color = "green",
	},
	{
		name = "grafana",
		image = "grafana/grafana",
		state = "exited",
		ports = "",
		cpu = 0,
		mem = 0,
		color = "yellow",
	},
}

local LOGS = {
	{ "INFO", "GET /api/projects 200 12ms" },
	{ "INFO", "GET /api/user/me 200 4ms" },
	{ "DEBUG", "cache hit projects:list (redis)" },
	{ "INFO", "POST /api/deploy 202 31ms" },
	{ "WARN", "slow query 182ms: SELECT * FROM builds" },
	{ "INFO", "GET /health 200 1ms" },
	{ "INFO", "ws client connected id=7f3a" },
	{ "ERROR", "upstream timeout /api/metrics (5000ms)" },
	{ "INFO", "GET /api/builds?limit=20 200 18ms" },
	{ "DEBUG", "job queued build#1284 → worker" },
}

local ACTIONS = {
	{ "r", 0xf0450, "Restart", "restart", "Xbblue" },
	{ "s", 0xf04db, "Stop", "stop", "Xbpeach" },
	{ "l", 0xf18d, "Follow logs", "logs", "Xbteal" },
	{ "e", 0xf489, "Exec shell", "exec", "Xbgreen" },
	{ "i", 0xf05a, "Inspect", "inspect", "Xbmauve" },
	{ "d", 0xf01b4, "Remove", "remove", "Xbred" },
}

local SPARK = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }

local function setup_highlights()
	local c = T.c
	local set = function(name, v)
		vim.api.nvim_set_hl(0, name, v)
	end
	set("DPillRun", { fg = c.crust, bg = c.green, bold = true })
	set("DPillExit", { fg = c.subtext, bg = c.surface1, bold = true })
	set("DPillWait", { fg = c.crust, bg = c.yellow, bold = true })
	set("DLvlINFO", { fg = c.crust, bg = c.blue, bold = true })
	set("DLvlDEBUG", { fg = c.subtext, bg = c.surface1, bold = true })
	set("DLvlWARN", { fg = c.crust, bg = c.yellow, bold = true })
	set("DLvlERROR", { fg = c.crust, bg = c.red, bold = true })
	set("DSel", { bg = c.surface1 })
	set("DBorderSky", { fg = "#3e6a80", bg = c.base })
	set("DBorderGreen", { fg = "#3f6b4a", bg = c.base })
	set("DBorderPeach", { fg = "#7a5a45", bg = c.base })
	set("DPopBorder", { fg = c.mauve, bg = c.mantle })
	set("DPopTitle", { fg = c.crust, bg = c.mauve, bold = true })
	set("DPop", { fg = c.text, bg = c.mantle })
	set("DPopSel", { fg = c.text, bg = c.surface0, bold = true })
	-- the chart, hotter towards the top
	local heat = {
		c.green,
		c.green,
		c.green,
		c.green,
		c.yellow,
		c.yellow,
		c.yellow,
		c.peach,
		c.peach,
		c.red,
	}
	for i, col in ipairs(heat) do
		set("DHeat" .. i, { fg = col })
	end
end

function M.read_real()
	local out = {}
	for _, line in ipairs(vim.fn.systemlist({ "docker", "ps", "-a", "--format", "{{json .}}" })) do
		local ok, c = pcall(vim.json.decode, line)
		if ok then
			out[#out + 1] = {
				name = c.Names,
				image = c.Image,
				state = c.State,
				ports = c.Ports or "",
				cpu = 0,
				mem = 0,
				color = "blue",
			}
		end
	end
	return out
end

local function load_hl(v)
	return v > 0.6 and "Xred" or v > 0.35 and "Xyellow" or "Xgreen"
end

function M.open(opts)
	opts = opts or {}
	T.setup()
	setup_highlights()
	local view, win = T.screen({ snap = false, press_key = false })
	local list = opts.real and M.read_real() or vim.deepcopy(DEMO)
	local containers = {}
	for i, c in ipairs(list) do
		containers[i] = {
			data = c,
			state = m.signal(c.state),
			cpu = m.animated(c.cpu, { duration = 800, easing = "in_out_cubic" }),
			mem = m.animated(c.mem, { duration = 800, easing = "in_out_cubic" }),
		}
	end
	local sel = m.signal(1)
	local history = m.signal({})
	local logs = m.signal({})
	local toast = m.signal(nil)
	local full = m.signal(false)
	local net_in = m.animated(1.2, { duration = 900, easing = "in_out_cubic" })
	local net_out = m.animated(340, { duration = 900, easing = "in_out_cubic" })
	local A = {}

	local function running()
		local n = 0
		for _, c in ipairs(containers) do
			n = n + (c.state() == "running" and 1 or 0)
		end
		return n
	end

	local function StatusPill(c)
		return function()
			local s = c.state()
			if s == "running" then
				return m.inline(" ● RUNNING   ", "DPillRun")
			elseif s == "exited" then
				return m.inline(" ○ EXITED    ", "DPillExit")
			end
			return m.inline({
				m.inline(" ", "DPillWait"),
				m.loader({ name = "dots", style = "DPillWait" }),
				m.inline((" %-9s"):format(s:upper()), "DPillWait"),
			})
		end
	end

	local function Row(c, i)
		local selected = function()
			return sel() == i
		end
		local accent = "X" .. c.data.color
		return m.flex({
			style = function()
				return selected() and "DSel" or nil
			end,
			gap = 2,
			on_press = function()
				sel(i)
				A.actions()
			end,
			m.inline({
				m.inline(function()
					return selected() and "▌" or " "
				end, "XSelBar"),
				m.inline(" " .. ic(0xf308) .. " ", accent),
				m.inline({ c.data.name, width = 9, style = "Xb" .. c.data.color }),
			}),
			m.inline({ c.data.image, width = 16, style = "XMuted" }),
			m.inline({ width = 13, StatusPill(c) }),
			m.inline({
				m.inline("cpu ", "XMuted"),
				m.progress({
					value = function()
						return c.cpu()
					end,
					width = 14,
					style = function()
						return load_hl(c.cpu())
					end,
					track = "XTrack",
				}),
				m.inline(function()
					return (" %3d%%"):format(math.floor(c.cpu() * 100 + 0.5))
				end, "Xbtext"),
			}),
			m.inline({
				m.inline("mem ", "XMuted"),
				m.progress({
					value = function()
						return c.mem() / 512
					end,
					width = 8,
					style = "Xmauve",
					track = "XTrack",
				}),
				m.inline(function()
					return ("%5dMB"):format(math.floor(c.mem()))
				end, "Xsubtext"),
			}),
			m.inline(c.data.ports, "Xteal"),
		})
	end

	local function Containers()
		local rows = {}
		for i, c in ipairs(containers) do
			rows[#rows + 1] = Row(c, i)
		end
		return T.card(m, "Containers", ic(0xf308), "Xsky", rows, {
			border_style = "DBorderSky",
			badge = m.inline({
				m.inline(function()
					return " " .. running() .. " running "
				end, "DPillRun"),
				m.inline(" " .. #containers .. " total", "XMuted"),
			}),
		})
	end

	local function Tile(icon, label, color, value)
		return m.block({
			grow = 1,
			basis = 0,
			border = "rounded",
			border_style = "DBorder"
				.. (color == "green" and "Green" or color == "peach" and "Peach" or "Sky"),
			padding = { 0, 1 },
			m.flex({
				justify = "between",
				m.inline({ m.inline(ic(icon) .. "  ", "X" .. color), m.inline(label, "XMuted") }),
				m.inline(value, "Xb" .. color),
			}),
		})
	end

	local function Stats()
		return m.flex({
			gap = 1,
			Tile(0xf4bc, "CPU", "sky", function()
				local total = 0
				for _, c in ipairs(containers) do
					total = total + c.cpu()
				end
				return ("%d%%"):format(math.floor(total / #containers * 100 + 0.5))
			end),
			Tile(0xefc5, "Memory", "mauve", function()
				local total = 0
				for _, c in ipairs(containers) do
					total = total + c.mem()
				end
				return ("%d MB / 8 GB"):format(math.floor(total))
			end),
			Tile(0xf0201, "Net", "teal", function()
				return ("↓%.1f MB/s ↑%d KB/s"):format(net_in(), math.floor(net_out()))
			end),
			Tile(0xf43a, "Uptime", "peach", "3d 4h 12m"),
		})
	end

	local function Chart()
		local H = 10
		local lines = {}
		for row = H, 1, -1 do
			lines[#lines + 1] = m.block({
				white_space = "nowrap",
				overflow_x = "hidden",
				m.inline(row == H and "100%" or row == 1 and "  0%" or "    ", "XDim"),
				m.inline(" │", "XDim"),
				m.inline(function()
					local h = history()
					local out = {}
					for k = 1, #h do
						local level = h[k] * H - (row - 1)
						out[k] = level >= 1 and "█"
							or level > 0 and SPARK[math.max(1, math.floor(level * 8))]
							or " "
					end
					return table.concat(out)
				end, "DHeat" .. row),
			})
		end
		return T.card(
			m,
			function()
				return "CPU · " .. containers[sel()].data.name
			end,
			ic(0xf4bc),
			"Xgreen",
			lines,
			{
				grow = 1,
				basis = 0,
				overflow_x = "hidden",
				border_style = "DBorderGreen",
				badge = m.inline("last 60s", "XMuted"),
			}
		)
	end

	local function FullscreenButton()
		return m.button({
			on_press = function()
				full(not full())
			end,
			m.inline(function()
				return full() and (" " .. ic(0xf0294) .. " exit ")
					or (" " .. ic(0xf0293) .. " fullscreen ")
			end, "XKeyDim"),
			m.inline(" f ", "XKey"),
		})
	end

	local function Logs(lines, props)
		local shown = m.memo(function()
			local l = logs()
			return vim.list_slice(l, math.max(1, #l - lines + 1), #l)
		end)
		return T.card(
			m,
			function()
				return "Logs · " .. containers[sel()].data.name
			end,
			ic(0xf18d),
			"Xpeach",
			{
				m.each(shown, function(l)
					local e = l()
					return m.block({
						white_space = "nowrap",
						overflow_x = "hidden",
						text_overflow = "…",
						m.inline(e.time .. " ", "XDim"),
						m.inline((" %-5s "):format(e.level), "DLvl" .. e.level),
						m.inline(" " .. e.text, e.level == "ERROR" and "Xred" or "Xsubtext"),
					})
				end, {
					key = function(e)
						return e.id
					end,
				}),
			},
			vim.tbl_extend("force", {
				grow = 1,
				basis = 0,
				overflow_x = "hidden",
				border_style = "DBorderPeach",
				badge = m.flex({
					gap = 2,
					m.inline({
						m.loader({ name = "dots", style = "Xgreen" }),
						m.inline(" following", "XMuted"),
					}),
					FullscreenButton(),
				}),
			}, props or {})
		)
	end

	local function TopBar()
		return m.flex({
			justify = "between",
			style = "XCard",
			padding = { 0, 1 },
			m.inline({
				m.inline(" " .. ic(0xf308) .. " docker ", "Xbgsky"),
				m.inline("  context ", "XMuted"),
				m.inline("default", "Xbmauve"),
				m.inline("   compose ", "XMuted"),
				m.inline("devstack", "Xbpeach"),
			}),
			m.inline({
				m.inline(" Containers ", "Xbgsky"),
				m.inline("  Images  ", "Xsubtext"),
				m.inline("  Volumes  ", "Xsubtext"),
				m.inline("  Networks ", "Xsubtext"),
			}),
		})
	end

	local function KeyBar()
		local keys = {
			{ "enter", "actions" },
			{ "r", "restart" },
			{ "s", "stop" },
			{ "f", "fullscreen logs" },
			{ "j/k", "select" },
			{ "q", "quit" },
		}
		local spans = {}
		for _, k in ipairs(keys) do
			spans[#spans + 1] = m.inline(" " .. k[1] .. " ", "XKeyDim")
			spans[#spans + 1] = m.inline(" " .. k[2] .. "   ", "XMuted")
		end
		return m.flex({ justify = "center", m.inline(spans) })
	end

	view:render(m.block({
		TopBar(),
		m.show(
			full,
			m.block({ padding = { 0, 1 }, Logs(24, { height = 25 }) }),
			m.block({
				m.block({ padding = { 0, 1 }, Stats(), Containers() }),
				m.flex({ gap = 1, padding = { 0, 1 }, Chart(), Logs(11) }),
			})
		),
		KeyBar(),
		m.show(
			function()
				return toast() ~= nil
			end,
			m.block({
				position = "absolute",
				top = 1,
				right = 2,
				z = 20,
				border = "rounded",
				border_style = "Xgreen",
				style = "XCard",
				padding = { 0, 1 },
				m.inline(function()
					return toast() or ""
				end, "Xbgreen"),
			})
		),
	}))

	-- live data
	-- A minute of history to start with, around the container's load, so the
	-- chart is full from the first frame.
	local hist = {}
	local function seed_history(i)
		local base = containers[i].data.cpu
		for k = 1, 54 do
			hist[k] = base > 0
					and math.max(
						0.02,
						math.min(
							0.95,
							base + math.sin(k / 5 + i) * 0.07 + (math.random() - 0.5) * 0.06
						)
					)
				or 0
		end
		history(vim.deepcopy(hist))
	end
	seed_history(1)
	local tick, log_id = 0, 0
	local function push_log()
		log_id = log_id + 1
		local e = LOGS[(log_id - 1) % #LOGS + 1]
		local l = vim.deepcopy(logs())
		l[#l + 1] = { id = log_id, time = os.date("%H:%M:%S"), level = e[1], text = e[2] }
		while #l > 24 do
			table.remove(l, 1)
		end
		logs(l)
	end
	for _ = 1, 24 do
		push_log()
	end
	T.every(900, function()
		tick = tick + 1
		for _, c in ipairs(containers) do
			if c.state() == "running" then
				local base = c.data.cpu
				c.cpu(
					math.max(
						0.01,
						math.min(
							0.97,
							base + (math.random() - 0.5) * 0.12 + math.sin(tick / 6) * 0.06
						)
					)
				)
				c.mem(c.data.mem * (0.98 + math.random() * 0.04))
			else
				c.cpu(0)
				c.mem(0)
			end
		end
		net_in(0.9 + math.random() * 0.6)
		net_out(280 + math.random() * 140)
		table.remove(hist, 1)
		hist[#hist + 1] = containers[sel()].cpu()
		history(vim.deepcopy(hist))
	end)
	T.every(650, push_log)

	-- Each toast clears only itself, not a newer one shown meanwhile.
	local toast_id = 0
	local function flash(text)
		toast_id = toast_id + 1
		local id = toast_id
		toast(text)
		T.after(1600, function()
			if toast_id == id then
				toast(nil)
			end
		end)
	end

	function A.move(d)
		sel(math.max(1, math.min(#containers, sel() + d)))
		seed_history(sel())
	end
	function A.restart()
		local c = containers[sel()]
		c.state(c.state() == "running" and "restarting" or "starting")
		T.after(1400, function()
			c.state("running")
			c.data.cpu = c.data.cpu > 0 and c.data.cpu or 0.22
			c.data.mem = c.data.mem > 0 and c.data.mem or 128
		end)
	end
	function A.stop()
		local c = containers[sel()]
		c.state("stopping")
		T.after(1000, function()
			c.state("exited")
		end)
	end
	function A.run(action)
		local name = containers[sel()].data.name
		if action == "restart" then
			A.restart()
		elseif action == "stop" then
			A.stop()
		elseif action == "logs" then
			flash(ic(0xf18d) .. "  Following logs of " .. name)
		elseif action == "exec" then
			flash(ic(0xf489) .. "  Opening a shell in " .. name)
		elseif action == "inspect" then
			flash(ic(0xf05a) .. "  Inspecting " .. name)
		elseif action == "remove" then
			flash(ic(0xf01b4) .. "  Removed " .. name)
		end
	end

	-- the actions popup, in a window of its own over a dimmed screen
	function A.actions()
		local c = containers[sel()]
		local pick = m.signal(1)
		local pop = Markup.window({
			position = "float",
			relative = "editor",
			width = 44,
			height = #ACTIONS + 5,
			row = 6 + sel(),
			col = 26,
			border = "rounded",
			title = " " .. ic(0xf308) .. " " .. c.data.name .. " ",
			title_pos = "center",
			enter = true,
			minimal = true,
			dim = 0.45,
			wo = {
				winhighlight = "NormalFloat:DPop,MarkupNormal:DPop,FloatBorder:DPopBorder,FloatTitle:DPopTitle",
			},
		})
		local pview = Markup.view(pop, { hide_cursor = true, press_key = false })
		local rows = {}
		for k, a in ipairs(ACTIONS) do
			local on = function()
				return pick() == k
			end
			rows[k] = m.flex({
				justify = "between",
				style = function()
					return on() and "DPopSel" or "DPop"
				end,
				on_press = function()
					pick(k)
					A.choose()
				end,
				m.inline({
					m.inline(function()
						return on() and "▌" or " "
					end, "XSelBar"),
					m.inline(" " .. ic(a[2]) .. "  ", a[5]),
					m.inline(a[3], a[4] == "remove" and "Xred" or "Xtext"),
				}),
				m.inline({
					m.inline(" " .. a[1] .. " ", function()
						return on() and "XKey" or "XKeyDim"
					end),
					m.inline(" "),
				}),
			})
		end
		pview:render(m.block({
			style = "DPop",
			padding = { 0, 1 },
			m.flex({
				justify = "between",
				m.inline(c.data.image, "XMuted"),
				StatusPill(c),
			}),
			m.newl(),
			rows,
			m.newl(),
			m.flex({
				justify = "center",
				m.inline("j/k move · enter run · esc close", "XDim"),
			}),
		}))
		local function close()
			pop:close()
		end
		function A.choose()
			local action = ACTIONS[pick()][4]
			close()
			A.run(action)
		end
		function A.pick(d)
			pick((pick() - 1 + d) % #ACTIONS + 1)
		end
		local pmap = function(lhs, fn)
			vim.keymap.set("n", lhs, fn, { buffer = pop.buf, nowait = true })
		end
		pmap("j", function()
			A.pick(1)
		end)
		pmap("k", function()
			A.pick(-1)
		end)
		pmap("<CR>", A.choose)
		pmap("<Esc>", close)
		pmap("q", close)
		for k, a in ipairs(ACTIONS) do
			pmap(a[1], function()
				pick(k)
				A.choose()
			end)
		end
	end

	M.actions = A
	local map = function(lhs, fn)
		vim.keymap.set("n", lhs, fn, { buffer = win.buf, nowait = true })
	end
	map("j", function()
		A.move(1)
	end)
	map("k", function()
		A.move(-1)
	end)
	map("r", A.restart)
	map("s", A.stop)
	map("<CR>", A.actions)
	map("f", function()
		full(not full())
	end)
	map("<Esc>", function()
		full(false)
	end)
	return view
end

return M
