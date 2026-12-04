-- Welcome dashboard: quick actions, recent projects with git state,
-- pull requests with CI, commit activity heatmap and a startup footer.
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

local ACTIONS = {
	{ "f", ic(0xf0349), "Find file", "Xblue" },
	{ "r", ic(0xf1da), "Recent files", "Xlavender" },
	{ "g", ic(0xe702), "Git", "Xpeach" },
	{ "d", ic(0xf308), "Docker", "Xsky" },
	{ "p", ic(0xf407), "Pull requests", "Xmauve" },
	{ "c", ic(0xf013), "Config", "Xyellow" },
	{ "l", ic(0xf04b2), "Lazy", "Xteal" },
	{ "q", ic(0xf011), "Quit", "Xred" },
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

local function Actions(sel)
	local rows = {}
	for i, a in ipairs(ACTIONS) do
		local key, icon, label, hl = a[1], a[2], a[3], a[4]
		rows[#rows + 1] = m.flex({
			on_press = function() end,
			on_hover = function(on)
				if on then
					sel(i)
				end
			end,
			style = function()
				return sel() == i and "XSel" or nil
			end,
			m.inline({
				m.inline(function()
					return sel() == i and "▌" or " "
				end, "XSelBar"),
				m.inline(" " .. icon .. "  ", hl),
				m.inline(label, function()
					return sel() == i and "Xbtext" or "Xsubtext"
				end),
			}),
			m.inline({
				m.inline(" " .. key .. " ", function()
					return sel() == i and "XKey" or "XKeyDim"
				end),
				m.inline(" "),
			}),
			justify = "between",
		})
	end
	local today = {
		{ "10:00", "Standup", "Xsky" },
		{ "14:30", "Review #48", "Xyellow" },
		{ "17:00", "Ship v0.9.0", "Xgreen" },
	}
	local agenda = {}
	for _, t in ipairs(today) do
		agenda[#agenda + 1] = m.block({
			m.inline("  " .. t[1] .. "  ", "XMuted"),
			m.inline("● ", t[3]),
			m.inline(t[2], "Xsubtext"),
		})
	end
	return T.card(m, "Quick actions", ic(0xf0e7), "Xmauve", {
		rows,
		m.newl(),
		m.block({ m.inline(ic(0xf073) .. " ", "Xpeach"), m.inline("Today", "XCardTitle") }),
		agenda,
	}, { width = 36 })
end

local function Projects(list)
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
	return T.card(m, "Recent projects", ic(0xf07c), "Xblue", rows, {
		badge = m.inline(#list .. " repos", "XMuted"),
		width = 36,
	})
end

local CI =
	{ pass = { ic(0xf058), "Xgreen" }, fail = { ic(0xf057), "Xred" }, run = { "", "Xyellow" } }
local REVIEW = { approved = "Xgreen", merged = "Xmauve", review = "Xyellow", changes = "Xred" }

local function PullRequests(heat, reveal)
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
		m.newl(),
		m.flex({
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
	}, { width = 36 })
end

function M.open(opts)
	opts = opts or {}
	T.setup()
	local view = T.screen()
	local header = m.signal(0)
	local cards = m.signal(0)
	local sel = m.signal(1)
	local heat = heat_levels(17, 7)
	local reveal = m.animated(0, { duration = 1400, easing = "out_cubic" })
	local ms = m.animated(0, { duration = 900, easing = "out_cubic" })

	local function card(n, el)
		return m.show(function()
			return cards() >= n
		end, el, m.block({ width = 40, height = 17 }))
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
		m.flex({
			gap = 2,
			margin_top = 1,
			card(1, Actions(sel)),
			card(2, Projects(M.projects(opts.real))),
			card(3, PullRequests(heat, reveal)),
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
	}))

	for i = 1, #HEADER do
		T.after(i * 70, function()
			header(i)
		end)
	end
	for i = 1, 3 do
		T.after(500 + i * 160, function()
			cards(i)
		end)
	end
	T.after(950, function()
		reveal(17)
		ms(214)
	end)
	return view
end

return M
