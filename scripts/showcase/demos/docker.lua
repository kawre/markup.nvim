-- Docker TUI: containers with live CPU and memory, a CPU history chart and
-- streaming logs of the selected container. `opts.real` reads `docker ps`.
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
	},
	{
		name = "postgres",
		image = "postgres:16",
		state = "running",
		ports = "5432→5432",
		cpu = 0.12,
		mem = 96,
	},
	{
		name = "redis",
		image = "redis:7-alpine",
		state = "running",
		ports = "6379→6379",
		cpu = 0.05,
		mem = 14,
	},
	{
		name = "worker",
		image = "python:3.12-slim",
		state = "running",
		ports = "",
		cpu = 0.58,
		mem = 240,
	},
	{
		name = "nginx",
		image = "nginx:1.27",
		state = "running",
		ports = "80→8080",
		cpu = 0.03,
		mem = 9,
	},
	{ name = "grafana", image = "grafana/grafana", state = "exited", ports = "", cpu = 0, mem = 0 },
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
local LEVEL = { INFO = "Xblue", DEBUG = "XMuted", WARN = "Xyellow", ERROR = "Xred" }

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
			}
		end
	end
	return out
end

local SPARK = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }

function M.open(opts)
	opts = opts or {}
	T.setup()
	local view, win = T.screen({ snap = false })
	local list = opts.real and M.read_real() or vim.deepcopy(DEMO)
	local containers = {}
	for i, c in ipairs(list) do
		containers[i] = {
			data = c,
			state = m.signal(c.state),
			cpu = m.animated(c.cpu, { duration = 500, easing = "out_cubic" }),
			mem = m.animated(c.mem, { duration = 500, easing = "out_cubic" }),
		}
	end
	local sel = m.signal(1)
	local history = m.signal({})
	local logs = m.signal({})
	local tick = 0

	local function Row(c, i)
		local selected = function()
			return sel() == i
		end
		local function state_view()
			local s = c.state()
			if s == "running" then
				return m.inline("● running ", "Xgreen")
			elseif s == "exited" then
				return m.inline("○ exited  ", "XMuted")
			else
				return m.inline({
					m.loader({ name = "dots", style = "Xyellow" }),
					m.inline(" " .. s, "Xyellow"),
				})
			end
		end
		return m.flex({
			style = function()
				return selected() and "XSel" or nil
			end,
			gap = 2,
			m.inline({
				m.inline(function()
					return selected() and "▌" or " "
				end, "XSelBar"),
				m.inline(" " .. ic(0xf308) .. " ", "Xsky"),
				m.inline({
					c.data.name,
					width = 9,
					style = function()
						return selected() and "Xbtext" or "Xtext"
					end,
				}),
			}),
			m.inline({ c.data.image, width = 16, style = "XMuted" }),
			m.inline({ width = 11, state_view }),
			m.inline({
				m.inline("cpu ", "XDim"),
				m.progress({
					value = function()
						return c.cpu()
					end,
					width = 12,
					style = function()
						return c.cpu() > 0.6 and "Xred" or c.cpu() > 0.35 and "Xyellow" or "Xgreen"
					end,
					track = "XTrack",
				}),
				m.inline(function()
					return (" %3d%%"):format(math.floor(c.cpu() * 100 + 0.5))
				end, "Xsubtext"),
			}),
			m.inline({
				m.inline("mem ", "XDim"),
				m.inline(function()
					return ("%4dMB"):format(math.floor(c.mem()))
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
		local running = function()
			local n = 0
			for _, c in ipairs(containers) do
				n = n + (c.state() == "running" and 1 or 0)
			end
			return n
		end
		return T.card(m, "Containers", ic(0xf308), "Xsky", rows, {
			badge = m.inline({
				m.inline(function()
					return running() .. " running"
				end, "Xgreen"),
				m.inline(" / " .. #containers .. " ", "XMuted"),
			}),
		})
	end

	local function Chart()
		local H = 10
		local lines = {}
		for row = H, 1, -1 do
			lines[#lines + 1] = m.block({
				white_space = "nowrap",
				overflow_x = "hidden",
				m.inline(function()
					return row == H and "100%" or row == 1 and "  0%" or "    "
				end, "XDim"),
				m.inline(" │", "XDim"),
				m.inline(function()
					local h = history()
					local out = {}
					for k = 1, #h do
						local v = h[k] * H
						local level = v - (row - 1)
						if level >= 1 then
							out[k] = "█"
						elseif level > 0 then
							out[k] = SPARK[math.max(1, math.floor(level * 8))]
						else
							out[k] = " "
						end
					end
					return table.concat(out)
				end, function()
					local c = containers[sel()]
					return c.cpu() > 0.6 and "Xred" or c.cpu() > 0.35 and "Xyellow" or "Xgreen"
				end),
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
			{ grow = 1, basis = 0, overflow_x = "hidden", badge = m.inline("last 60s", "XMuted") }
		)
	end

	local function Logs()
		return T.card(m, "Logs", ic(0xf18d), "Xpeach", {
			m.each(logs, function(l)
				local e = l()
				return m.block({
					white_space = "nowrap",
					overflow_x = "hidden",
					text_overflow = "…",
					m.inline(e.time .. " ", "XDim"),
					m.inline(("%-5s "):format(e.level), LEVEL[e.level]),
					m.inline(e.text, e.level == "ERROR" and "Xred" or "Xsubtext"),
				})
			end, {
				key = function(e)
					return e.id
				end,
			}),
		}, {
			grow = 1,
			basis = 0,
			overflow_x = "hidden",
			badge = m.inline({
				m.loader({ name = "dots", style = "Xgreen" }),
				m.inline(" following", "XMuted"),
			}),
		})
	end

	local function TopBar()
		return m.flex({
			justify = "between",
			style = "XCard",
			padding = { 0, 1 },
			m.inline({
				m.inline(" " .. ic(0xf308) .. " ", "Xbgsky"),
				m.inline("  docker  ", "Xbtext"),
				m.inline("context ", "XMuted"),
				m.inline("default", "Xmauve"),
				m.inline("   compose ", "XMuted"),
				m.inline("devstack", "Xpeach"),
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
			{ "s", "stop" },
			{ "r", "restart" },
			{ "l", "logs" },
			{ "e", "exec" },
			{ "d", "remove" },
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
		m.block({ padding = { 0, 1 }, Containers() }),
		m.flex({ gap = 1, padding = { 0, 1 }, Chart(), Logs() }),
		KeyBar(),
	}))

	-- live data
	local hist = {}
	for _ = 1, 52 do
		hist[#hist + 1] = 0
	end
	local log_id = 0
	local function push_log()
		log_id = log_id + 1
		local e = LOGS[(log_id - 1) % #LOGS + 1]
		local l = vim.deepcopy(logs())
		l[#l + 1] = { id = log_id, time = os.date("%H:%M:%S"), level = e[1], text = e[2] }
		while #l > 12 do
			table.remove(l, 1)
		end
		logs(l)
	end
	for _ = 1, 11 do
		push_log()
	end
	local stops = {}
	stops[#stops + 1] = T.every(280, function()
		tick = tick + 1
		for _, c in ipairs(containers) do
			if c.state() == "running" then
				local base = c.data.cpu
				c.cpu(
					math.max(
						0.01,
						math.min(
							0.97,
							base + (math.random() - 0.5) * 0.35 + math.sin(tick / 4) * 0.1
						)
					)
				)
				c.mem(c.data.mem * (0.95 + math.random() * 0.1))
			else
				c.cpu(0)
				c.mem(0)
			end
		end
		table.remove(hist, 1)
		hist[#hist + 1] = containers[sel()].cpu()
		history(vim.deepcopy(hist))
	end)
	stops[#stops + 1] = T.every(650, push_log)

	local A = {}
	function A.move(d)
		sel(math.max(1, math.min(#containers, sel() + d)))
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
	return view
end

return M
