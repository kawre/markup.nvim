-- Welcome dashboard: a bar of navigation buttons, each focused by its key,
-- over tiles for recent projects, pull requests with CI and activity, and
-- today's agenda with your Jira sprint. Focusing a button lights up the tile it belongs to.
--
-- Keys: the letter on a button focuses it, h / l / <Tab> move the focus,
-- <CR> opens the focused one.
local m = require("mochi")
local T = require("demos.theme")
local Mascot = require("demos.mascot")
local ic = T.ic

local M = {}

local HEADER = {
	"███╗   ██╗███████╗ ██████╗ ██╗   ██╗██╗███╗   ███╗",
	"████╗  ██║██╔════╝██╔═══██╗██║   ██║██║████╗ ████║",
	"██╔██╗ ██║█████╗  ██║   ██║██║   ██║██║██╔████╔██║",
	"██║╚██╗██║██╔══╝  ██║   ██║╚██╗ ██╔╝██║██║╚██╔╝██║",
	"██║ ╚████║███████╗╚██████╔╝ ╚████╔╝ ██║██║ ╚═╝ ██║",
	"╚═╝  ╚═══╝╚══════╝ ╚═════╝   ╚═══╝  ╚═╝╚═╝     ╚═╝",
}

-- key, icon, label, tile it lights up
local NAV = {
	{ "f", ic(0xf0349), "Files" },
	{ "r", ic(0xf07c), "Recent projects", "projects" },
	{ "p", ic(0xf407), "Pull requests", "prs" },
	{ "t", ic(0xf073), "Today", "today" },
	{ "g", ic(0xe702), "Git" },
	{ "d", ic(0xf308), "Docker" },
	{ "c", ic(0xf013), "Config" },
}

-- How much of its limits each coding agent has used: the window of 5 hours and
-- the week. Sample data.
local AGENTS = {
	{ name = "Claude Code", color = "peach", five = 0.36, week = 0.19 },
	{ name = "Codex", color = "green", five = 0.43, week = 0.07 },
}

-- Demo data; `M.projects()` reads real repositories when `real` is set.
local PROJECTS = {
	{
		name = "mochi.nvim",
		branch = "master",
		dirty = 3,
		ahead = 1,
		lang = ic(0xe620),
		lang_hl = "Xblue",
		ago = "2m",
	},
	{
		name = "leetcode.nvim",
		branch = "redesign",
		dirty = 0,
		ahead = 4,
		lang = ic(0xe620),
		lang_hl = "Xblue",
		ago = "1h",
	},
	{
		name = "api-gateway",
		branch = "feat/rate-limit",
		dirty = 7,
		ahead = 0,
		lang = ic(0xe627),
		lang_hl = "Xsky",
		ago = "3h",
	},
	{
		name = "dotfiles",
		branch = "main",
		dirty = 1,
		ahead = 0,
		lang = ic(0xf313),
		lang_hl = "Xsky",
		ago = "1d",
	},
	{
		name = "web-console",
		branch = "fix/auth",
		dirty = 0,
		ahead = 2,
		lang = ic(0xe628),
		lang_hl = "Xblue",
		ago = "2d",
	},
	{
		name = "infra",
		branch = "main",
		dirty = 0,
		ahead = 0,
		lang = ic(0xf1062),
		lang_hl = "Xmauve",
		ago = "4d",
	},
}

local PRS = {
	{ num = 54, title = "feat(dashboard): welcome screen", ci = "pass", review = "approved" },
	{ num = 52, title = "chore(master): release 0.8.0", ci = "pass", review = "merged" },
	{ num = 48, title = "fix(picker): match visible rows", ci = "run", review = "review" },
	{ num = 47, title = "perf(engine): cache text runs", ci = "fail", review = "changes" },
}

function M.projects(real)
	if not real then
		return PROJECTS
	end
	local out = {}
	for dir in vim.fs.dir(vim.fn.expand("~/projects")) do
		local path = vim.fn.expand("~/projects/" .. dir)
		if vim.uv.fs_stat(path .. "/.git") then
			local branch =
				vim.trim(vim.fn.system({ "git", "-C", path, "branch", "--show-current" }))
			local dirty = #vim.fn.systemlist({ "git", "-C", path, "status", "--porcelain" })
			out[#out + 1] = {
				name = dir,
				branch = branch,
				dirty = dirty,
				ahead = 0,
				lang = ic(0xf07b),
				lang_hl = "Xblue",
				ago = "",
			}
		end
	end
	return out
end

local function heat_levels(weeks, seed)
	math.randomseed(seed)
	local cells = {}
	for w = 1, weeks do
		cells[w] = {}
		for d = 1, 7 do
			local base = (d == 1 or d == 7) and 0.25 or 0.75
			local r = math.random() * base + (w / weeks) * 0.35
			cells[w][d] = r < 0.25 and 0 or r < 0.45 and 1 or r < 0.65 and 2 or r < 0.85 and 3 or 4
		end
	end
	return cells
end

-- The logo's colors: a looped gradient that flows along the letters, sakura,
-- cream and matcha like hanami dango, and a shine that sweeps across them now
-- and then.
local LOGO_STOPS =
	{ 0xf29bb7, 0xf7b9cb, 0xf8dcd2, 0xf3e7dc, 0xc9d9a6, 0xaecb8a, 0xc9d9a6, 0xf8dcd2 }
local LOGO_STEPS = 32

local function logo_highlights()
	local n = #LOGO_STOPS
	for i = 0, LOGO_STEPS - 1 do
		local p = i / LOGO_STEPS * n
		local a, b = LOGO_STOPS[math.floor(p) % n + 1], LOGO_STOPS[(math.floor(p) + 1) % n + 1]
		local f = p - math.floor(p)
		local color = 0
		for shift = 16, 0, -8 do
			local ca, cb = bit.band(bit.rshift(a, shift), 255), bit.band(bit.rshift(b, shift), 255)
			color = bit.bor(color, bit.lshift(math.floor(ca + (cb - ca) * f + 0.5), shift))
		end
		vim.api.nvim_set_hl(0, "XLogo" .. i, { fg = color })
	end
	vim.api.nvim_set_hl(0, "XLogoShine", { fg = 0xfffaf5, bold = true })
	vim.api.nvim_set_hl(0, "XLogoGlow", { fg = 0xffe0ea })
end

-- Sparkles around the logo: position, and an offset into the twinkle.
local SPARKLES = {
	{ 17, 0, 0 },
	{ 18, 4, 23 },
	{ 73, 0, 7 },
	{ 77, 3, 17 },
	{ 74, 5, 29 },
}

-- The mascot, two pixels to a cell: a half block in the top pixel's color over
-- the bottom one's, with a highlight for each pair of colors.
local function mascot_cell(frame, x, y)
	local top = frame[2 * y + 1]:sub(x + 1, x + 1)
	local bot = frame[2 * y + 2]:sub(x + 1, x + 1)
	if top == "." and bot == "." then
		return
	end
	local function color(k)
		return k == "." and T.c.base or Mascot.palette[k]
	end
	local name = "XMascot_" .. (top == "." and "_" or top) .. (bot == "." and "_" or bot)
	if vim.fn.hlexists(name) == 0 then
		vim.api.nvim_set_hl(0, name, { fg = color(top), bg = color(bot) })
	end
	return "▀", name
end

--- Which frame the mascot shows at tick `t`: a hop every two seconds, and a
--- blink now and then.
local function mascot_frame(t)
	if t % 40 < 3 then
		return Mascot.frames.squash
	end
	if t % 70 >= 66 then
		return Mascot.frames.blink
	end
	return Mascot.frames.idle
end
local TWINKLE = { "·", "✧", "✦", "✧", "·" }

--- The logo, drawn on a canvas: redrawing it every tick lays nothing out.
--- Its rows come in one by one as `shown` grows, a gradient flows along the
--- letters, a shine sweeps across them now and then, and sparkles twinkle.
local function Header(shown)
	logo_highlights()
	local phase = m.signal(0)
	local tick = 0
	T.every(50, function()
		tick = tick + 1
		phase(tick)
	end)
	local rows = {}
	for i, line in ipairs(HEADER) do
		rows[i] = vim.fn.split(line, "\\zs")
	end
	local width, left = 80, 22 -- the mascot, then the letters 22 cells in

	return m.flex({
		justify = "center",
		m.canvas({
			width = width,
			height = #HEADER,
			draw = function(ctx)
				local t = phase()
				local cycle = t % 64
				local band = cycle < 24 and (cycle / 24 * (#rows[1] + 16) - 8) or -100
				local frame = mascot_frame(t)
				for y = 0, #HEADER - 1 do
					if shown() > y then
						for x = 0, 15 do
							local ch, hl = mascot_cell(frame, x, y)
							if ch then
								ctx:set(2 + x, y, ch, hl)
							end
						end
					end
				end
				for y, chars in ipairs(rows) do
					if shown() >= y then
						for k, ch in ipairs(chars) do
							if ch ~= " " then
								local hl
								if ch ~= "█" then
									hl = "XHeaderShadow"
								else
									local d = math.abs(k - band - y)
									hl = d < 1.5 and "XLogoShine"
										or d < 3 and "XLogoGlow"
										or "XLogo" .. math.floor(k * 0.9 - t * 0.6) % LOGO_STEPS
								end
								ctx:set(left + k - 1, y - 1, ch, hl)
							end
						end
					end
				end
				if shown() >= #HEADER then
					for _, sp in ipairs(SPARKLES) do
						local f = math.floor((t + sp[3]) / 4) % 12
						if f < #TWINKLE then
							ctx:set(
								sp[1],
								sp[2],
								TWINKLE[f + 1],
								f == 2 and "XLogoShine" or "XLogoGlow"
							)
						end
					end
				end
			end,
		}),
	})
end

local function Nav(focus, activate)
	local buttons = {}
	for i, n in ipairs(NAV) do
		local on = function()
			return focus() == i
		end
		buttons[i] = m.button({
			on_press = function()
				focus(i)
				activate()
			end,
			on_hover = function(hovered)
				if hovered then
					focus(i)
				end
			end,
			style = function()
				return on() and "XNavOn" or "XNavOff"
			end,
			padding_left = 1,
			m.inline(n[2] .. " " .. n[3] .. " "),
			m.inline(" " .. n[1] .. " ", function()
				return on() and "XNavKeyOn" or "XNavKeyOff"
			end),
		})
	end
	return m.flex({ justify = "center", gap = 2, buttons })
end

local TODAY = {
	{ "10:00", "Standup", "Xsky" },
	{ "14:30", "Review #48", "Xyellow" },
	{ "17:00", "Ship v0.9.0", "Xgreen" },
}
local JIRA_STATUS = {
	prog = { " IN PROG ", "XJiraProg" },
	review = { " REVIEW  ", "XJiraReview" },
	todo = { " TO DO   ", "XJiraTodo" },
	done = { " DONE    ", "XJiraDone" },
}
local Jira = require("demos.jira")

--- The button in a tile's header that opens it, as <CR> does.
local function OpenButton(open)
	return m.button({
		on_press = open,
		m.inline(" ⏎ open ", "XKeyDim"),
	})
end

local function jira_highlights()
	local c = T.c
	vim.api.nvim_set_hl(0, "XJiraProg", { fg = c.crust, bg = c.blue, bold = true })
	vim.api.nvim_set_hl(0, "XJiraReview", { fg = c.crust, bg = c.mauve, bold = true })
	vim.api.nvim_set_hl(0, "XJiraTodo", { fg = c.subtext, bg = c.surface1, bold = true })
	vim.api.nvim_set_hl(0, "XJiraDone", { fg = c.crust, bg = c.green, bold = true })
	vim.api.nvim_set_hl(0, "XJiraKey", { fg = c.sapphire, bold = true })
end

local function Today(card_props, sprint, issues)
	local agenda = {}
	for _, t in ipairs(TODAY) do
		agenda[#agenda + 1] = m.block({
			m.inline(t[1] .. "  ", "XMuted"),
			m.inline("● ", t[3]),
			m.inline(t[2], "Xtext"),
		})
	end
	-- the issues assigned to you, live from the board
	local mine = m.memo(function()
		local out = {}
		for _, i in ipairs(issues()) do
			if i.who == "you" and #out < 5 then
				out[#out + 1] = i
			end
		end
		return out
	end)
	card_props.badge = OpenButton(card_props.open)
	card_props.open = nil
	return T.card(m, "Today", ic(0xf073), "Xpeach", {
		agenda,
		m.flex({
			margin_top = 1,
			justify = "between",
			m.inline({
				m.inline(ic(0xe75c) .. " ", "Xblue"),
				m.inline("Jira", "XCardTitle"),
				m.inline(" · Sprint 14", "XMuted"),
			}),
			m.inline("3 days left", "XMuted"),
		}),
		m.flex({
			gap = 1,
			m.progress({
				value = function()
					return sprint()
				end,
				width = 28,
				style = "Xblue",
				track = "XTrack",
			}),
			m.inline(function()
				return ("%d%%"):format(math.floor(sprint() * 100 + 0.5))
			end, "Xbblue"),
		}),
		m.block({
			margin_top = 1,
			m.each(mine, function(item)
				local j = item()
				local status, prio = JIRA_STATUS[j.status], Jira.PRIORITY[j.prio]
				return m.flex({
					gap = 1,
					m.inline({ m.inline(prio[1] .. " ", prio[2]), m.inline(j.key, "XJiraKey") }),
					m.block({
						j.title,
						style = j.status == "done" and "XDone" or "Xtext",
						grow = 1,
						basis = 0,
						white_space = "nowrap",
						overflow_x = "hidden",
						text_overflow = "…",
					}),
					m.inline(status[1], status[2]),
				})
			end, {
				key = function(j)
					return j.key .. j.status
				end,
			}),
		}),
	}, card_props)
end

local function Projects(list, card_props)
	local rows = {}
	for _, p in ipairs(list) do
		local state = {}
		if p.dirty > 0 then
			state[#state + 1] = m.inline("● " .. p.dirty .. " ", "Xpeach")
		end
		if p.ahead > 0 then
			state[#state + 1] = m.inline("↑" .. p.ahead .. " ", "Xgreen")
		end
		if #state == 0 then
			state[1] = m.inline("✓ ", "Xgreen")
		end
		rows[#rows + 1] = m.block({
			m.flex({
				justify = "between",
				m.inline({ m.inline(p.lang .. " ", p.lang_hl), m.inline(p.name, "Xbtext") }),
				m.inline(p.ago, "XMuted"),
			}),
			m.flex({
				justify = "between",
				m.inline({
					m.inline("  " .. ic(0xe0a0) .. " ", "Xmauve"),
					m.inline(p.branch, "Xmauve"),
				}),
				m.inline(state),
			}),
		})
	end
	card_props.badge =
		m.flex({ gap = 2, m.inline(#list .. " repos", "XMuted"), OpenButton(card_props.open) })
	card_props.open = nil
	return T.card(m, "Recent projects", ic(0xf07c), "Xblue", rows, card_props)
end

local CI =
	{ pass = { ic(0xf058), "Xgreen" }, fail = { ic(0xf057), "Xred" }, run = { "", "Xyellow" } }
local REVIEW = { approved = "Xgreen", merged = "Xmauve", review = "Xyellow", changes = "Xred" }

local function PullRequests(heat, reveal, card_props)
	card_props.badge = OpenButton(card_props.open)
	card_props.open = nil
	local rows = {}
	for _, pr in ipairs(PRS) do
		local ci = CI[pr.ci]
		rows[#rows + 1] = m.flex({
			gap = 1,
			m.inline({
				pr.ci == "run" and m.loader({ name = "dots", style = "Xyellow" })
					or m.inline(ci[1], ci[2]),
				m.inline(" #" .. pr.num, "XMuted"),
			}),
			m.block({
				pr.title,
				style = "Xtext",
				grow = 1,
				basis = 0,
				white_space = "nowrap",
				overflow_x = "hidden",
				text_overflow = "…",
			}),
			m.inline(pr.review, REVIEW[pr.review]),
		})
	end
	-- activity heatmap
	local grid = {}
	for d = 1, 7 do
		local line = {}
		for w = 1, #heat do
			line[#line + 1] = m.inline(function()
				return reveal() >= w and "■ " or "  "
			end, "XHeat" .. heat[w][d])
		end
		grid[#grid + 1] = m.block({ line, white_space = "nowrap" })
	end
	return T.card(m, "Pull requests", ic(0xf407), "Xgreen", {
		rows,
		m.flex({
			margin_top = 1,
			justify = "between",
			m.inline("Activity", "XCardTitle"),
			m.inline({
				m.inline(function()
					return tostring(math.floor(reveal() / #heat * 1284))
				end, "Xbgreen"),
				m.inline(" commits this year", "XMuted"),
			}),
		}),
		grid,
	}, card_props)
end

--- The usage of the agents in one bordered row, as information only: each bar
--- fills as its value moves, and turns red at 90% or more, when the limit is
--- close.
local function AiUsage(values)
	local function Meter(label, value, color)
		local function hot()
			return value() >= 0.9
		end
		return m.inline({
			m.inline(label .. " ", "XMuted"),
			m.progress({
				value = function()
					return value()
				end,
				width = 8,
				style = function()
					return hot() and "Xred" or "X" .. color
				end,
				track = "XTrack",
			}),
			m.inline(function()
				return (" %3d%%"):format(math.floor(value() * 100 + 0.5))
			end, function()
				return hot() and "Xbred" or "Xbtext"
			end),
		})
	end
	local cells = {}
	for i, agent in ipairs(AGENTS) do
		cells[i] = m.inline({
			m.inline(ic(0xf06a9) .. " ", "X" .. agent.color),
			m.inline(agent.name .. "  ", "Xb" .. agent.color),
			Meter("5h", values[i].five, agent.color),
			m.inline("   "),
			Meter("week", values[i].week, agent.color),
		})
	end
	return m.block({
		border = "rounded",
		border_style = "XCardBorder",
		padding = { 0, 1 },
		m.flex({
			justify = "between",
			white_space = "nowrap",
			m.inline({
				m.inline(ic(0xf0ad0) .. " ", "Xmauve"),
				m.inline("AI usage", "XCardTitle"),
			}),
			cells,
		}),
	})
end

function M.open(opts)
	opts = opts or {}
	T.setup()
	jira_highlights()
	local view, win = T.screen({ snap = false, press_key = false })
	local header = m.signal(0)
	local cards = m.signal(0)
	local nav = m.signal(false)
	local focus = m.signal(1)
	local toast = m.signal(nil)
	local heat = heat_levels(17, 7)
	local reveal = m.animated(0, { duration = 1400, easing = "out_cubic" })
	local ms = m.animated(0, { duration = 900, easing = "out_cubic" })
	local sprint = m.animated(0, { duration = 1400, easing = "out_cubic" })
	local usage = {}
	for i = 1, #AGENTS do
		usage[i] = {
			five = m.animated(0, { duration = 1300, easing = "out_cubic" }),
			week = m.animated(0, { duration = 1300, easing = "out_cubic" }),
		}
	end
	local issues = m.signal(Jira.sample())
	local revealed = false
	-- the sprint bar follows the board, once it has filled in the first time
	m.effect(function()
		local p = Jira.progress(issues())
		if revealed then
			sprint(p)
		end
	end)
	local projects = M.projects(opts.real)

	local function activate()
		local n = NAV[focus()]
		if n[4] == "today" then
			Jira.open(issues)
			return
		end
		toast(n[2] .. "  Opening " .. n[3] .. "…")
		T.after(1400, function()
			toast(nil)
		end)
	end

	-- A tile, drawn with a lit border while its button has the focus.
	local function tile(n, key, build)
		local lit = function()
			return NAV[focus()][4] == key
		end
		local function props(on)
			return {
				width = 36,
				compact = true,
				border_style = on and "XCardFocus" or "XCardBorder",
				-- for the tile's open button: focus its nav button and open it
				open = function()
					for i, nav_item in ipairs(NAV) do
						if nav_item[4] == key then
							focus(i)
						end
					end
					activate()
				end,
			}
		end
		return m.show(
			function()
				return cards() >= n
			end,
			m.show(lit, build(props(true)), build(props(false))),
			m.block({ width = 40, height = 15 })
		)
	end

	view:render(m.block({
		padding = { 1, 3 },
		Header(header),
		m.flex({
			justify = "center",
			m.inline({
				m.inline("Good evening, ", "Xsubtext"),
				m.inline("kawre", "Xbmauve"),
				m.inline("  ·  ", "XDim"),
				m.inline(ic(0xf073) .. " " .. os.date("%a %b %d"), "Xsubtext"),
				m.inline("  ·  ", "XDim"),
				m.inline(ic(0xe312) .. " 4°C cloudy", "Xsky"),
				m.inline("  ·  ", "XDim"),
				m.inline("⚡ ", "Xyellow"),
				m.inline("47", "Xbyellow"),
				m.inline(" plugins, ", "XMuted"),
				m.inline(function()
					return ("%.1fms"):format(ms() / 10)
				end, "Xbyellow"),
			}),
		}),
		m.block({
			margin_top = 1,
			m.show(nav, Nav(focus, activate), m.newl()),
		}),
		m.flex({
			gap = 2,
			margin_top = 1,
			justify = "center",
			tile(1, "projects", function(p)
				return Projects(projects, p)
			end),
			tile(2, "prs", function(p)
				return PullRequests(heat, reveal, p)
			end),
			tile(3, "today", function(p)
				return Today(p, sprint, issues)
			end),
		}),
		m.show(function()
			return cards() >= 4
		end, AiUsage(usage), m.block({ height = 3 })),
		m.show(
			function()
				return toast() ~= nil
			end,
			m.block({
				position = "absolute",
				top = 0,
				right = 0,
				z = 20,
				border = "rounded",
				border_style = "Xmauve",
				style = "XCard",
				padding = { 0, 1 },
				m.inline(function()
					return toast() or ""
				end, "Xbmauve"),
			})
		),
	}))

	for i = 1, #HEADER do
		T.after(i * 70, function()
			header(i)
		end)
	end
	T.after(480, function()
		nav(true)
	end)
	for i = 1, 4 do
		T.after(560 + i * 160, function()
			cards(i)
		end)
	end
	T.after(1000, function()
		reveal(17)
		ms(214)
		revealed = true
		sprint(Jira.progress(issues()))
		for i, agent in ipairs(AGENTS) do
			T.after(i * 140, function()
				usage[i].five(agent.five)
				usage[i].week(agent.week)
			end)
		end
	end)

	local A = {}
	function A.focus(i)
		focus(i)
	end
	function A.move(d)
		focus((focus() - 1 + d) % #NAV + 1)
	end
	A.activate = activate
	M.actions = A
	local map = function(lhs, fn)
		vim.keymap.set("n", lhs, fn, { buffer = win.buf, nowait = true })
	end
	for i, n in ipairs(NAV) do
		map(n[1], function()
			A.focus(i)
		end)
	end
	map("l", function()
		A.move(1)
	end)
	map("<Tab>", function()
		A.move(1)
	end)
	map("h", function()
		A.move(-1)
	end)
	map("<S-Tab>", function()
		A.move(-1)
	end)
	map("<CR>", activate)
	return view
end

return M
