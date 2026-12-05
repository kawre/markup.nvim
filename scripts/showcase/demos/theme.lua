-- Shared palette for the showcase TUIs: mochi colors, sakura pink as the accent
-- (still called mauve), cream text and matcha green, on dark red bean.
local M = {}

function M.ic(n)
	return vim.fn.nr2char(n)
end

M.c = {
	crust = "#141013",
	mantle = "#1b1619",
	base = "#211b1f",
	surface0 = "#30282d",
	surface1 = "#45393f",
	surface2 = "#5c4d54",
	overlay = "#8f7f85",
	subtext = "#bcaba8",
	text = "#f3e7dc",
	rosewater = "#f8dcd2",
	pink = "#f7b9cb",
	mauve = "#f29bb7",
	red = "#ea8089",
	peach = "#f3b289",
	yellow = "#f1d593",
	green = "#aecb8a",
	teal = "#8fcbb2",
	sky = "#9dcfd6",
	sapphire = "#88b9cf",
	blue = "#a0b5e3",
	lavender = "#d9bde3",
}

function M.setup()
	local c = M.c
	local set = function(name, v)
		vim.api.nvim_set_hl(0, name, v)
	end
	set("Normal", { fg = c.text, bg = c.base })
	set("NormalFloat", { fg = c.text, bg = c.base })
	set("MochiNormal", { fg = c.text, bg = c.base })
	set("FloatBorder", { fg = c.surface1, bg = c.base })
	set("LineNr", { fg = c.surface1 })
	for name, col in pairs(c) do
		set("X" .. name, { fg = col })
		set("Xb" .. name, { fg = col, bold = true })
		set("Xbg" .. name, { fg = c.crust, bg = col, bold = true })
	end
	set("XCard", { bg = c.mantle })
	set("XCardBorder", { fg = c.surface0, bg = c.base })
	set("XCardTitle", { fg = c.lavender, bold = true })
	set("XSel", { bg = c.surface0 })
	set("XSelBar", { fg = c.mauve, bg = c.surface0 })
	set("XHeaderShadow", { fg = c.surface1 })
	set("XMuted", { fg = c.overlay })
	set("XDim", { fg = c.surface2 })
	set("XKey", { fg = c.crust, bg = c.mauve, bold = true })
	set("XKeyDim", { fg = c.subtext, bg = c.surface0, bold = true })
	set("XTrack", { fg = c.surface0, bg = c.surface0 })
	set("XNavOn", { fg = c.crust, bg = c.mauve, bold = true })
	set("XNavKeyOn", { fg = c.mauve, bg = c.crust, bold = true })
	set("XNavOff", { fg = c.subtext, bg = c.surface0 })
	set("XNavKeyOff", { fg = c.text, bg = c.surface1, bold = true })
	set("XCardFocus", { fg = c.mauve, bg = c.base })
	-- tree-sitter, for `m.code`
	local ts = {
		["@keyword"] = c.mauve,
		["@keyword.return"] = c.mauve,
		["@keyword.function"] = c.mauve,
		["@string"] = c.green,
		["@function"] = c.blue,
		["@function.call"] = c.blue,
		["@function.method.call"] = c.blue,
		["@function.builtin"] = c.peach,
		["@variable"] = c.text,
		["@variable.member"] = c.lavender,
		["@variable.parameter"] = c.red,
		["@property"] = c.lavender,
		["@number"] = c.peach,
		["@boolean"] = c.peach,
		["@constant"] = c.peach,
		["@operator"] = c.sky,
		["@punctuation"] = c.overlay,
		["@punctuation.bracket"] = c.overlay,
		["@punctuation.delimiter"] = c.overlay,
	}
	for name, col in pairs(ts) do
		set(name, { fg = col })
	end
	set("@comment", { fg = c.overlay, italic = true })
	set("XDiffAdd", { bg = "#28302a" })
	set("XDiffDel", { bg = "#3b2429" })
	set("XDone", { fg = c.overlay, strikethrough = true })
	-- heatmap levels
	local heat = { c.surface0, "#46553a", "#66804c", "#8aa868", c.green }
	for i, col in ipairs(heat) do
		set("XHeat" .. (i - 1), { fg = col })
	end
end

--- A card: rounded border, title row, content.
function M.card(m, title, icon, icon_hl, children, props)
	props = props or {}
	local p = {
		border = "rounded",
		border_style = "XCardBorder",
		padding = { 0, 1 },
		m.flex({
			justify = "between",
			m.inline({ m.inline(icon .. " ", icon_hl or "Xmauve"), m.inline(title, "XCardTitle") }),
			props.badge or m.inline(""),
		}),
	}
	if not props.compact then
		p[#p + 1] = m.newl()
	end
	p[#p + 1] = children
	for k, v in pairs(props) do
		if k ~= "badge" and k ~= "compact" then
			p[k] = v
		end
	end
	return m.block(p)
end

--- Calls fn every `ms` until the returned stop is called.
function M.every(ms, fn)
	local t = vim.uv.new_timer()
	t:start(ms, ms, vim.schedule_wrap(fn))
	return function()
		if not t:is_closing() then
			t:stop()
			t:close()
		end
	end
end

function M.after(ms, fn)
	vim.defer_fn(fn, ms)
end

--- A full-screen view in the current window.
function M.screen(opts)
	local win = Mochi.window({
		position = "float",
		width = 0,
		height = 0,
		border = "none",
		enter = true,
		minimal = true,
		backdrop = false,
	})
	return Mochi.view(win, vim.tbl_extend("force", { hide_cursor = true, snap = true }, opts or {})),
		win
end

return M
