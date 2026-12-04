-- Welcome dashboard: a bar of navigation buttons, each focused by its key,
-- over tiles for recent projects, pull requests with CI and activity, and
-- today's agenda with your Jira sprint. Focusing a button lights up the tile it belongs to.
--
-- Keys: the letter on a button focuses it, h / l / <Tab> move the focus,
-- <CR> opens the focused one.
local m = require("markup")
local T = require("demos.theme")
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
local GRADIENT = { "Xblue", "Xsapphire", "Xsky", "Xteal", "Xgreen" }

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

-- Demo data; `M.projects()` reads real repositories when `real` is set.
local PROJECTS = {
	{
		name = "markup.nvim",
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

local function Header(shown)
	local lines = {}
	for i, line in ipairs(HEADER) do
		local spans = {}
		local w = vim.fn.strchars(line)
		local seg = math.ceil(w / #GRADIENT)
		local run, run_hl = "", nil
		for k = 0, w - 1 do
			local ch = vim.fn.strcharpart(line, k, 1)
			local hl = ch == "█" and GRADIENT[math.floor(k / seg) + 1] or "XHeaderShadow"
			if hl ~= run_hl and run ~= "" then
				spans[#spans + 1] = m.inline(run, run_hl)
				run = ""
			end
			run, run_hl = run .. ch, hl
		end
		spans[#spans + 1] = m.inline(run, run_hl)
		lines[#lines + 1] = m.block({
			m.inline(function()
				return shown() >= i and "" or string.rep(" ", w)
			end),
			m.show(function()
				return shown() >= i
			end, m.inline(spans)),
		})
	end
	return m.flex({ justify = "center", m.block(lines) })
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
-- Sample issues assigned to you in the current sprint.
local JIRA = {
	{ "MKP-142", "Nav buttons", "prog", "high" },
	{ "MKP-138", "Picker row match", "review", "medium" },
	{ "MKP-151", "Text run cache", "todo", "high" },
	{ "MKP-133", "Font fallback", "todo", "low" },
	{ "MKP-127", "Agent recipes", "done", "low" },
}
local JIRA_STATUS = {
	prog = { " IN PROG ", "XJiraProg" },
	review = { " REVIEW  ", "XJiraReview" },
	todo = { " TO DO   ", "XJiraTodo" },
	done = { " DONE    ", "XJiraDone" },
}
local PRIORITY = {
	high = { ic(0xf062), "Xred" },
	medium = { ic(0xf068), "Xyellow" },
	low = { ic(0xf063), "Xblue" },
}

local function jira_highlights()
	local c = T.c
	vim.api.nvim_set_hl(0, "XJiraProg", { fg = c.crust, bg = c.blue, bold = true })
	vim.api.nvim_set_hl(0, "XJiraReview", { fg = c.crust, bg = c.mauve, bold = true })
	vim.api.nvim_set_hl(0, "XJiraTodo", { fg = c.subtext, bg = c.surface1, bold = true })
	vim.api.nvim_set_hl(0, "XJiraDone", { fg = c.crust, bg = c.green, bold = true })
	vim.api.nvim_set_hl(0, "XJiraKey", { fg = c.sapphire, bold = true })
end

local function Today(card_props, sprint)
	local agenda = {}
	for _, t in ipairs(TODAY) do
		agenda[#agenda + 1] = m.block({
			m.inline(t[1] .. "  ", "XMuted"),
			m.inline("● ", t[3]),
			m.inline(t[2], "Xtext"),
		})
	end
	local issues = {}
	for _, j in ipairs(JIRA) do
		local status, prio = JIRA_STATUS[j[3]], PRIORITY[j[4]]
		issues[#issues + 1] = m.flex({
			gap = 1,
			m.inline({ m.inline(prio[1] .. " ", prio[2]), m.inline(j[1], "XJiraKey") }),
			m.block({
				j[2],
				style = j[3] == "done" and "XDone" or "Xtext",
				grow = 1,
				basis = 0,
				white_space = "nowrap",
				overflow_x = "hidden",
				text_overflow = "…",
			}),
			m.inline(status[1], status[2]),
		})
	end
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
		m.block({ margin_top = 1, issues }),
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
	card_props.badge = m.inline(#list .. " repos", "XMuted")
	return T.card(m, "Recent projects", ic(0xf07c), "Xblue", rows, card_props)
end

local CI =
	{ pass = { ic(0xf058), "Xgreen" }, fail = { ic(0xf057), "Xred" }, run = { "", "Xyellow" } }
local REVIEW = { approved = "Xgreen", merged = "Xmauve", review = "Xyellow", changes = "Xred" }

local function PullRequests(heat, reveal, card_props)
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
	local projects = M.projects(opts.real)

	local function activate()
		local n = NAV[focus()]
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
			margin_top = 1,
			m.inline({
				m.inline("Good evening, ", "Xsubtext"),
				m.inline("kawre", "Xbmauve"),
				m.inline("  ·  ", "XDim"),
				m.inline(ic(0xf073) .. " " .. os.date("%a %b %d"), "Xsubtext"),
				m.inline("  ·  ", "XDim"),
				m.inline(ic(0xe312) .. " 4°C cloudy", "Xsky"),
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
				return Today(p, sprint)
			end),
		}),
		m.show(
			function()
				return cards() >= 3
			end,
			m.flex({
				justify = "center",
				margin_top = 1,
				m.inline({
					m.inline("⚡ ", "Xyellow"),
					m.inline("Neovim loaded ", "XMuted"),
					m.inline("47", "Xbyellow"),
					m.inline(" plugins in ", "XMuted"),
					m.inline(function()
						return ("%.1fms"):format(ms() / 10)
					end, "Xbyellow"),
				}),
			}),
			m.block({ margin_top = 1, " " })
		),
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
	for i = 1, 3 do
		T.after(560 + i * 160, function()
			cards(i)
		end)
	end
	T.after(1000, function()
		reveal(17)
		ms(214)
		sprint(0.62)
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
