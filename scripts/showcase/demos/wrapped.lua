-- Neovim 2026 Wrapped: a year in the editor as sliding story pages, with big
-- pixel numbers that count up, a language bar race, a year of activity and a
-- card to share. The numbers are sample data.
--
-- Keys: l / <Right> / <Space> next page, h / <Left> previous, q close.
local m = require("markup")
local T = require("demos.theme")
local ic = T.ic

local M = {}

local floor = math.floor

-- 3x5 pixel font. Each pixel is drawn two cells wide so it looks square.
local FONT = {
	A = { ".#.", "#.#", "###", "#.#", "#.#" },
	B = { "##.", "#.#", "##.", "#.#", "##." },
	C = { ".##", "#..", "#..", "#..", ".##" },
	D = { "##.", "#.#", "#.#", "#.#", "##." },
	E = { "###", "#..", "##.", "#..", "###" },
	F = { "###", "#..", "##.", "#..", "#.." },
	G = { ".##", "#..", "#.#", "#.#", ".##" },
	H = { "#.#", "#.#", "###", "#.#", "#.#" },
	I = { "###", ".#.", ".#.", ".#.", "###" },
	K = { "#.#", "#.#", "##.", "#.#", "#.#" },
	L = { "#..", "#..", "#..", "#..", "###" },
	M = { "#...#", "##.##", "#.#.#", "#...#", "#...#" },
	N = { "#..#", "##.#", "#.##", "#..#", "#..#" },
	O = { ".#.", "#.#", "#.#", "#.#", ".#." },
	P = { "##.", "#.#", "##.", "#..", "#.." },
	R = { "##.", "#.#", "##.", "#.#", "#.#" },
	S = { ".##", "#..", ".#.", "..#", "##." },
	T = { "###", ".#.", ".#.", ".#.", ".#." },
	U = { "#.#", "#.#", "#.#", "#.#", "###" },
	V = { "#.#", "#.#", "#.#", "#.#", ".#." },
	W = { "#...#", "#...#", "#.#.#", "#.#.#", ".#.#." },
	Y = { "#.#", "#.#", ".#.", ".#.", ".#." },
	["0"] = { "###", "#.#", "#.#", "#.#", "###" },
	["1"] = { ".#.", "##.", ".#.", ".#.", "###" },
	["2"] = { "###", "..#", "###", "#..", "###" },
	["3"] = { "###", "..#", "###", "..#", "###" },
	["4"] = { "#.#", "#.#", "###", "..#", "..#" },
	["5"] = { "###", "#..", "###", "..#", "###" },
	["6"] = { "###", "#..", "###", "#.#", "###" },
	["7"] = { "###", "..#", ".#.", ".#.", ".#." },
	["8"] = { "###", "#.#", "###", "#.#", "###" },
	["9"] = { "###", "#.#", "###", "..#", "###" },
	[","] = { ".", ".", ".", "#", "#" },
	["."] = { ".", ".", ".", ".", "#" },
	[" "] = { "..", "..", "..", "..", ".." },
}

--- Rows of `text` in the pixel font, each pixel `2 * scale` cells wide and
--- `scale` rows tall.
local function pixel_rows(text, scale)
	scale = scale or 1
	local rows = {}
	for r = 1, 5 do
		local line = {}
		for ch in text:upper():gmatch(".") do
			local glyph = FONT[ch] or FONT[" "]
			for px in glyph[r]:gmatch(".") do
				line[#line + 1] = (px == "#" and "█" or " "):rep(2 * scale)
			end
			line[#line + 1] = (" "):rep(2 * scale)
		end
		local s = table.concat(line)
		for _ = 1, scale do
			rows[#rows + 1] = s
		end
	end
	return rows
end

--- Big text, coloured by row from top to bottom. `text` may be a function.
local function Big(text, scale, gradient)
	local rows = {}
	for r = 1, 5 * (scale or 1) do
		local hl = gradient[floor((r - 1) / (5 * (scale or 1)) * #gradient) + 1]
		rows[r] = m.block({
			white_space = "nowrap",
			m.inline(function()
				local t = type(text) == "function" and text() or text
				return pixel_rows(t, scale)[r]
			end, hl),
		})
	end
	return m.flex({ justify = "center", m.block(rows) })
end

local function commas(n)
	local s = tostring(floor(n))
	return (s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

local function hl(name, v)
	vim.api.nvim_set_hl(0, name, v)
end

-- Each page has its own background and accents, as in the real thing.
local PAGES = {
	{ bg = "#1b0f3b", a = { "#ff7eb6", "#e46cf2", "#b98cff", "#8aa8ff" } },
	{ bg = "#062a1c", a = { "#c6ff8a", "#7cf29a", "#3fe0a0", "#1ec98f" } },
	{ bg = "#0b1636", a = { "#7fd8ff", "#7aa2ff", "#a68cff", "#e48cff" } },
	{ bg = "#33091d", a = { "#ffd166", "#ff9f5a", "#ff6b8b", "#ff4fa3" } },
	{ bg = "#05242a", a = { "#c6ff8a", "#8ef0b0", "#55d6c6", "#3bb8e0" } },
	{ bg = "#2b1700", a = { "#fff07a", "#ffc94d", "#ff9d3b", "#ff6f3b" } },
	{ bg = "#141224", a = { "#ff7eb6", "#ffb86b", "#c6ff8a", "#7fd8ff" } },
}

local function setup_highlights()
	local white, dim = "#f4f1ff", "#b8b2d6"
	for i, p in ipairs(PAGES) do
		hl("WPage" .. i, { fg = white, bg = p.bg })
		hl("WDim" .. i, { fg = dim, bg = p.bg })
		for k, col in ipairs(p.a) do
			hl(("WChip%d_%d"):format(i, k), { fg = p.bg, bg = col, bold = true })
		end
		for k, col in ipairs(p.a) do
			hl(("WA%d_%d"):format(i, k), { fg = col, bg = p.bg, bold = true })
			hl(("WBar%d_%d"):format(i, k), { fg = col, bg = p.bg })
		end
	end
	hl("WHeat0", { fg = "#16363b", bg = PAGES[5].bg })
	local heat = { "#1f5f4a", "#2f9a63", "#5fd17a", "#c6ff8a" }
	for k, col in ipairs(heat) do
		hl("WHeat" .. k, { fg = col, bg = PAGES[5].bg })
	end
	hl("WCard", { fg = white, bg = "#1f1b38" })
	hl("WCardDim", { fg = dim, bg = "#1f1b38" })
	hl("WCardBorder", { fg = "#ff7eb6", bg = PAGES[7].bg })
	for k, col in ipairs(PAGES[7].a) do
		hl("WCardA" .. k, { fg = col, bg = "#1f1b38", bold = true })
	end
end

local function grad(i)
	local g = {}
	for k = 1, 4 do
		g[k] = ("WA%d_%d"):format(i, k)
	end
	return g
end

--- Runs `fn` after `ms`, unless the page went away first.
local function later(ms, fn)
	local alive = true
	m.on_cleanup(function()
		alive = false
	end)
	vim.defer_fn(function()
		if alive then
			fn()
		end
	end, ms)
end

--- A line that fades in: blank until `ms` after the page shows.
local function Reveal(ms, el)
	local shown = m.signal(false)
	later(ms, function()
		shown(true)
	end)
	return m.show(shown, el, m.newl())
end

local function Center(children)
	return m.flex({ justify = "center", m.inline(children) })
end

local function Page(i, children)
	return m.block({
		style = "WPage" .. i,
		height = vim.o.lines,
		padding = { 2, 4 },
		children,
	})
end

-- 1 · intro
local function Intro()
	return Page(1, {
		m.newl(),
		m.newl(),
		m.newl(),
		Reveal(100, Center({ m.inline("✦  YOUR YEAR IN NEOVIM  ✦", "WA1_3") })),
		m.newl(),
		Reveal(300, Big("2026", 2, grad(1))),
		m.newl(),
		Reveal(
			900,
			Center({ m.inline("kawre", "WA1_1"), m.inline(", it was a big one.", "WPage1") })
		),
		Reveal(1300, Center({ m.inline("Let's look back at it.", "WDim1") })),
		m.newl(),
		m.newl(),
		m.newl(),
		Reveal(
			1800,
			Center({
				m.inline("press ", "WDim1"),
				m.inline(" → ", "WChip1_1"),
				m.inline(" to start ", "WDim1"),
				m.frames({ "▸", "▹" }, { interval = 400, style = "WA1_1" }),
			})
		),
	})
end

-- 2 · sessions
local MONTHS = { 61, 74, 92, 88, 103, 97, 84, 121, 133, 118, 141, 172 }
local function Sessions()
	local n = m.animated(0, { duration = 1600, easing = "out_cubic" })
	local grow = m.animated(0, { duration = 1200, easing = "out_cubic" })
	later(250, function()
		n(1284)
	end)
	later(900, function()
		grow(1)
	end)
	local H = 6
	local max = math.max(unpack(MONTHS))
	local chart = {}
	for row = H, 1, -1 do
		local cells = {}
		for k, v in ipairs(MONTHS) do
			cells[#cells + 1] = m.inline(function()
				local level = v / max * H * grow() - (row - 1)
				local ch = level >= 1 and "█"
					or level > 0 and ({ "▁", "▂", "▃", "▄", "▅", "▆", "▇" })[math.max(
						1,
						floor(level * 7)
					)]
					or " "
				return ch:rep(4) .. "  "
			end, k == #MONTHS and "WA2_1" or "WA2_3")
		end
		chart[#chart + 1] = Center(cells)
	end
	chart[#chart + 1] = Center({
		m.inline(
			"J     F     M     A     M     J     J     A     S     O     N     D     ",
			"WDim2"
		),
	})
	return Page(2, {
		Center({ m.inline("You opened Neovim", "WPage2") }),
		m.newl(),
		Big(function()
			return commas(n())
		end, 2, grad(2)),
		m.newl(),
		Center({
			m.inline("times this year. ", "WPage2"),
			m.inline("That's 3.5 a day, every day.", "WDim2"),
		}),
		m.newl(),
		chart,
		Reveal(
			1900,
			Center({ m.inline("December was your busiest month. Advent of Code?", "WA2_2") })
		),
	})
end

-- 3 · languages
local LANGS = {
	{ "Lua", 0xe620, 0.41 },
	{ "Rust", 0xe7a8, 0.27 },
	{ "TypeScript", 0xe628, 0.14 },
	{ "Python", 0xe606, 0.09 },
	{ "Markdown", 0xe73e, 0.05 },
}
local function Languages()
	local rows = {}
	for k, l in ipairs(LANGS) do
		local v = m.animated(0, { duration = 1200, easing = "out_cubic" })
		later(300 + k * 180, function()
			v(l[3])
		end)
		local style = ("WBar3_%d"):format((k - 1) % 4 + 1)
		rows[#rows + 1] = m.block({
			margin_bottom = 1,
			m.flex({
				gap = 2,
				m.inline({
					width = 16,
					m.inline(ic(l[2]) .. "  ", style),
					m.inline(l[1], "WPage3"),
				}),
				m.progress({
					value = function()
						return v() / 0.41
					end,
					width = 70,
					style = style,
					track = "WPage3",
				}),
				m.inline(function()
					return ("%2d%%"):format(floor(v() * 100 + 0.5))
				end, ("WA3_%d"):format((k - 1) % 4 + 1)),
			}),
		})
	end
	return Page(3, {
		Center({ m.inline("Your top languages", "WPage3") }),
		m.newl(),
		Big("LUA", 2, grad(3)),
		m.newl(),
		m.flex({ justify = "center", m.block(rows) }),
		Reveal(
			2000,
			Center({
				m.inline("41% Lua. ", "WA3_1"),
				m.inline("You configured more than you coded. We get it.", "WDim3"),
			})
		),
	})
end

-- 4 · motions
local KEYS = { { "ciw", 9412 }, { "dd", 7203 }, { "gcc", 4410 }, { "<C-d>", 3981 }, { ":w", 3310 } }
local function Motions()
	local n = m.animated(0, { duration = 1400, easing = "out_cubic" })
	later(500, function()
		n(9412)
	end)
	local list = {}
	for k, kv in ipairs(KEYS) do
		list[#list + 1] = Reveal(
			1100 + k * 150,
			m.flex({
				gap = 2,
				m.inline({ width = 4, m.inline(("#%d"):format(k), "WDim4") }),
				m.inline({ width = 8, m.inline(kv[1], ("WA4_%d"):format((k - 1) % 4 + 1)) }),
				m.inline({
					width = 20,
					m.inline(
						("▇"):rep(floor(kv[2] / 9412 * 20)),
						("WBar4_%d"):format((k - 1) % 4 + 1)
					),
				}),
				m.inline(commas(kv[2]), "WDim4"),
			})
		)
	end
	return Page(4, {
		Center({ m.inline("Your most used motion", "WPage4") }),
		m.newl(),
		Big("CIW", 2, grad(4)),
		m.newl(),
		Center({
			m.inline(function()
				return commas(n())
			end, "WA4_1"),
			m.inline(" times. Change inner word, your signature move.", "WPage4"),
		}),
		m.newl(),
		m.flex({ justify = "center", m.block(list) }),
	})
end

-- 5 · streak
local function Streak()
	local reveal = m.animated(0, { duration = 1500, easing = "out_cubic" })
	later(200, function()
		reveal(53)
	end)
	math.randomseed(2026)
	local cells = {}
	for w = 1, 53 do
		cells[w] = {}
		for d = 1, 7 do
			local base = (d == 1 or d == 7) and 0.45 or 0.9
			local r = math.random() * base + (w > 30 and w < 38 and 0.4 or 0)
			cells[w][d] = r < 0.2 and 0 or r < 0.4 and 1 or r < 0.6 and 2 or r < 0.85 and 3 or 4
		end
	end
	local grid = {}
	for d = 1, 7 do
		local line = {}
		for w = 1, 53 do
			line[w] = m.inline(function()
				return reveal() >= w and "■ " or "  "
			end, "WHeat" .. cells[w][d])
		end
		grid[d] = Center(line)
	end
	local function Stat(ms, big, label, k)
		return Reveal(
			ms,
			m.block({
				m.inline(big, ("WA5_%d"):format(k)),
				m.newl(),
				m.inline(label, "WDim5"),
			})
		)
	end
	return Page(5, {
		Center({ m.inline("You showed up.", "WPage5") }),
		m.newl(),
		Big("47 DAYS", 2, grad(5)),
		m.newl(),
		Center({ m.inline("in a row was your longest streak, from Aug 3 to Sep 18.", "WPage5") }),
		m.newl(),
		grid,
		m.newl(),
		m.flex({
			justify = "center",
			gap = 10,
			Stat(1700, "312 days", "active this year", 1),
			Stat(1850, "Tuesday", "your busiest day", 2),
			Stat(2000, "23:00", "your favourite hour " .. ic(0xf186), 3),
		}),
	})
end

-- 6 · personality
local function Personality()
	local traits = {
		{ "renamed 2,140 symbols", 1 },
		{ "deleted 31% of what you wrote", 2 },
		{ "left 0 TODOs behind", 3 },
		{ "u pressed 4,821 times", 4 },
	}
	local chips = {}
	for k, t in ipairs(traits) do
		chips[#chips + 1] = Reveal(
			1300 + k * 200,
			m.inline({
				m.inline(" " .. t[1] .. " ", ("WChip6_%d"):format(t[2])),
				m.inline("   "),
			})
		)
	end
	return Page(6, {
		Center({ m.inline("Your editor personality is", "WPage6") }),
		m.newl(),
		Reveal(300, Big("THE", 1, grad(6))),
		m.newl(),
		Reveal(600, Big("REFACTORER", 1, grad(6))),
		m.newl(),
		Reveal(1000, Center({ m.inline("You never write it once. You write it right.", "WDim6") })),
		m.newl(),
		m.flex({ justify = "center", m.inline(chips) }),
		m.newl(),
		Reveal(
			2400,
			Center({ m.inline("Only 4% of Neovim users share your personality.", "WA6_2") })
		),
	})
end

-- 7 · share card
local function CardYear()
	local rows = {}
	for r, line in ipairs(pixel_rows("2026", 1)) do
		rows[r] = m.block({ white_space = "nowrap", m.inline(line, "WCardA" .. math.min(4, r)) })
	end
	return m.flex({ justify = "center", m.block(rows) })
end

local function Share()
	local function Tile(label, value, k)
		return m.block({
			m.block({ label, style = "WCardDim" }),
			m.block({ value, style = "WCardA" .. k }),
		})
	end
	local card = m.block({
		border = "rounded",
		border_style = "WCardBorder",
		style = "WCard",
		padding = { 1, 3 },
		width = 64,
		m.flex({
			justify = "between",
			m.inline({
				m.inline(ic(0xe6ae) .. "  ", "WCardA4"),
				m.inline("NEOVIM WRAPPED", "WCardA1"),
			}),
			m.inline("kawre", "WCardDim"),
		}),
		m.newl(),
		CardYear(),
		m.newl(),
		m.grid({
			columns = 2,
			gap = { 1, 4 },
			Tile("Sessions", "1,284", 1),
			Tile("Hours in the editor", "1,032 h", 2),
			Tile("Top language", ic(0xe620) .. " Lua", 3),
			Tile("Top motion", "ciw", 4),
			Tile("Longest streak", "47 days", 3),
			Tile("Personality", "The Refactorer", 1),
		}),
		m.newl(),
		m.flex({
			justify = "between",
			m.inline({
				m.inline("▀▀▀▀", "WCardA1"),
				m.inline("▀▀▀▀", "WCardA2"),
				m.inline("▀▀▀▀", "WCardA3"),
				m.inline("▀▀▀▀", "WCardA4"),
			}),
			m.inline("made with markup.nvim", "WCardDim"),
		}),
	})
	return Page(7, {
		Center({ m.inline("That's a wrap.", "WPage7") }),
		Reveal(250, m.flex({ justify = "center", card })),
		m.newl(),
		Reveal(
			900,
			Center({
				m.inline(" s ", "XKey"),
				m.inline(" share   ", "WDim7"),
				m.inline(" r ", "XKeyDim"),
				m.inline(" replay   ", "WDim7"),
				m.inline(" q ", "XKeyDim"),
				m.inline(" close", "WDim7"),
			})
		),
	})
end

local RENDER = { Intro, Sessions, Languages, Motions, Streak, Personality, Share }

function M.open()
	T.setup()
	setup_highlights()
	local view, win = T.screen({ snap = false })
	local page = m.signal(1)

	local function Dots()
		local dots = {}
		for i = 1, #RENDER do
			dots[i] = m.inline(function()
				return i == page() and "━━━ " or "─── "
			end, function()
				return i <= page() and ("WA%d_1"):format(page()) or ("WDim%d"):format(page())
			end)
		end
		return m.block({
			position = "absolute",
			top = 0,
			left = 0,
			right = 0,
			z = 5,
			padding = { 0, 4 },
			style = function()
				return "WPage" .. page()
			end,
			m.flex({ justify = "center", m.inline(dots) }),
		})
	end

	view:render(m.block({
		m.slide(page, function(i)
			return RENDER[i]()
		end, { duration = 420 }),
		Dots(),
	}))

	local A = {}
	function A.next()
		page(math.min(#RENDER, page() + 1))
	end
	function A.prev()
		page(math.max(1, page() - 1))
	end
	M.actions = A
	local map = function(lhs, fn)
		vim.keymap.set("n", lhs, fn, { buffer = win.buf, nowait = true })
	end
	map("l", A.next)
	map("<Right>", A.next)
	map("<Space>", A.next)
	map("h", A.prev)
	map("<Left>", A.prev)
	map("r", function()
		page(1)
	end)
	map("q", function()
		win:close()
	end)
	return view
end

return M
