-- Portions adapted from folke/snacks.nvim (https://github.com/folke/snacks.nvim),
-- licensed under the Apache License, Version 2.0, with modifications.

---@class mochi.util
local M = {}

local key_cache = {} ---@type table<string, string>
local hl_groups = {} ---@type table<string, vim.api.keyset.highlight>

vim.api.nvim_create_autocmd("ColorScheme", {
	group = vim.api.nvim_create_augroup("mochi.util.hl", { clear = true }),
	callback = function()
		for hl_group, hl in pairs(hl_groups) do
			vim.api.nvim_set_hl(0, hl_group, hl)
		end
	end,
})

--- Ensures the hl groups are always set, even after a colorscheme change.
---@param groups table<string, string|vim.api.keyset.highlight> a link or a definition, by name
---@param opts? { prefix?: string, default?: boolean, managed?: boolean, ns?: integer }
function M.set_hl(groups, opts)
	opts = opts or {}
	for hl_group, hl in pairs(groups) do
		hl_group = opts.prefix and opts.prefix .. hl_group or hl_group
		hl = type(hl) == "string" and { link = hl } or hl --[[@as vim.api.keyset.highlight]]
		hl.default = opts.default
		if opts.managed ~= false then
			hl_groups[hl_group] = hl
		end
		vim.api.nvim_set_hl(opts.ns or 0, hl_group, hl)
	end
end

--- A color of a highlight group as `#rrggbb`, from the first of `group` that
--- has it, or nil.
---@param group string|string[] hl group to get color from
---@param prop? string property to get. Defaults to "fg"
---@return string?
function M.color(group, prop)
	prop = prop or "fg"
	group = type(group) == "table" and group or { group }
	---@cast group string[]
	for _, g in ipairs(group) do
		local hl = vim.api.nvim_get_hl(0, { name = g, link = false })
		if hl[prop] then
			return string.format("#%06x", hl[prop])
		end
	end
end

---Set buffer-local options.
---@package
---@param buf number
---@param bo vim.bo | table
function M.bo(buf, bo)
	for k, v in pairs(bo or {}) do
		vim.api.nvim_set_option_value(k, v, { buf = buf })
	end
end

---@package
---@param win number
---@param bo vim.bo | table
function M.wo(win, bo)
	for k, v in pairs(bo or {}) do
		vim.api.nvim_set_option_value(k, v, { win = win, scope = "local" })
	end
end
--- Calls `fn` at once, and then at most once every `ms` while it keeps being
--- asked for, with the last ask always answered: for what fires many times in a
--- row, such as each step of dragging a window's edge.
---@param fn function
---@param ms integer
---@return function throttled
---@return function cancel
function M.throttle(fn, ms)
	local timer ---@type uv.uv_timer_t?
	local again = false
	local stopped = false

	local function close_timer()
		if timer and not timer:is_closing() then
			timer:stop()
			timer:close()
		end
		timer = nil
	end

	local function stop()
		stopped = true
		again = false
		close_timer()
	end

	local function wait()
		timer = assert(vim.uv.new_timer())
		timer:start(ms, 0, function()
			vim.schedule(function()
				close_timer()
				if stopped then
					return
				end
				if again then
					again = false
					fn()
					wait()
				end
			end)
		end)
	end

	return function()
		stopped = false
		if timer then
			again = true
			return
		end
		fn()
		wait()
	end,
		stop
end

---@package
---@param str string
function M.keycode(str)
	return vim.api.nvim_replace_termcodes(str, true, true, true)
end

---@package
---@param key string
function M.normkey(key)
	if key_cache[key] then
		return key_cache[key]
	end
	local function norm(v)
		local l = v:lower()
		if l == "leader" then
			return M.normkey("<leader>")
		elseif l == "localleader" then
			return M.normkey("<localleader>")
		end
		return vim.fn.keytrans(M.keycode(("<%s>"):format(v)))
	end
	local orig = key
	key = key:gsub("<lt>", "<")
	local lower = key:lower()
	if lower == "<leader>" then
		key = vim.g.mapleader
		key = vim.fn.keytrans((not key or key == "") and "\\" or key)
	elseif lower == "<localleader>" then
		key = vim.g.maplocalleader
		key = vim.fn.keytrans((not key or key == "") and "\\" or key)
	else
		local extracted = {} ---@type string[]
		local function extract(v)
			v = v:sub(2, -2)
			if v:sub(2, 2) == "-" and v:sub(1, 1):find("[aAmMcCsS]") then
				local m = v:sub(1, 1):upper()
				m = m == "A" and "M" or m
				local k = v:sub(3)
				if #k > 1 then
					return norm(v)
				end
				if m == "C" then
					k = k:upper()
				elseif m == "S" then
					return k:upper()
				end
				return ("<%s-%s>"):format(m, k)
			end
			return norm(v)
		end
		local placeholder = "_#_"
		---@param v string
		key = key:gsub("(%b<>)", function(v)
			table.insert(extracted, extract(v))
			return placeholder
		end)
		key = vim.fn.keytrans(key):gsub("<lt>", "<")

		-- Restore extracted %b<> sequences
		local i = 0
		key = key:gsub(placeholder, function()
			i = i + 1
			return extracted[i] or ""
		end)
	end
	key_cache[orig] = key
	key_cache[key] = key
	return key
end

local transparent ---@type boolean?
--- Check if the colorscheme is transparent.
function M.is_transparent()
	if transparent == nil then
		transparent = M.color("Normal", "bg") == nil
		vim.api.nvim_create_autocmd("ColorScheme", {
			group = vim.api.nvim_create_augroup("mochi_util_transparent", { clear = true }),
			callback = function()
				transparent = nil
			end,
		})
	end
	return transparent
end

--- Mixes two `#rrggbb` colors: `alpha` of `fg` over `bg`.
---@param fg string foreground color
---@param bg string background color
---@param alpha number number between 0 and 1. 0 results in bg, 1 results in fg
---@return string
function M.blend(fg, bg, alpha)
	local bg_rgb =
		{ tonumber(bg:sub(2, 3), 16), tonumber(bg:sub(4, 5), 16), tonumber(bg:sub(6, 7), 16) }
	local fg_rgb =
		{ tonumber(fg:sub(2, 3), 16), tonumber(fg:sub(4, 5), 16), tonumber(fg:sub(6, 7), 16) }
	local blend = function(i)
		local ret = (alpha * fg_rgb[i] + ((1 - alpha) * bg_rgb[i]))
		return math.floor(math.min(math.max(0, ret), 255) + 0.5)
	end
	return string.format("#%02x%02x%02x", blend(1), blend(2), blend(3))
end

--- Colors mixed from the colorscheme, each `#rrggbb`.
---@class mochi.palette
---@field base string the window: the background a view draws on
---@field surface string cards, panels, the key bar: base, 6% towards the text
---@field raised string the selected row, a hovered button, an empty bar: base, 12% towards the text
---@field border string borders and separators: base, 22% towards the text
---@field faint string what is there but not active: base, 35% towards the text
---@field muted string labels, metadata, units: base, 60% towards the text
---@field text string content
---@field accent string titles, the selection, the main key
---@field ok string success, from `DiagnosticOk`
---@field warn string warnings, from `DiagnosticWarn`
---@field err string errors, from `DiagnosticError`
---@field info string information, from `DiagnosticInfo`

---@class mochi.palette.opts
---@field accent? string|string[] group whose foreground is the accent (`Function`)

--- Colors for a UI, mixed from the colorscheme: shades between its background
--- and its text, one accent, and a color per state. A colorscheme with no
--- background, as a transparent one, gets a dark or light one by `background`.
---@param opts? mochi.palette.opts
---@return mochi.palette
function M.palette(opts)
	opts = opts or {}
	local light = vim.o.background == "light"
	local window = { "MochiNormal", "NormalFloat", "Normal" }
	local base = M.color(window, "bg") or (light and "#eff1f5" or "#1e1e2e")
	local text = M.color(window, "fg") or (light and "#4c4f69" or "#cdd6f4")
	local function from(groups, fallback)
		return M.color(groups) or fallback
	end
	return {
		base = base,
		surface = M.blend(text, base, 0.06),
		raised = M.blend(text, base, 0.12),
		border = M.blend(text, base, 0.22),
		faint = M.blend(text, base, 0.35),
		muted = M.blend(text, base, 0.6),
		text = text,
		accent = from(opts.accent or "Function", light and "#1e66f5" or "#89b4fa"),
		ok = from({ "DiagnosticOk", "DiffAdd" }, light and "#40a02b" or "#a6e3a1"),
		warn = from({ "DiagnosticWarn", "WarningMsg" }, light and "#df8e1d" or "#f9e2af"),
		err = from({ "DiagnosticError", "ErrorMsg" }, light and "#d20f39" or "#f38ba8"),
		info = from({ "DiagnosticInfo", "Question" }, light and "#04a5e5" or "#89dceb"),
	}
end

--- The groups of every role, by name without a prefix, from a palette.
---@param p mochi.palette
---@return table<string, vim.api.keyset.highlight>
local function roles(p)
	local defs = {
		Title = { fg = p.accent, bold = true },
		Accent = { fg = p.accent },
		Text = { fg = p.text },
		Strong = { fg = p.text, bold = true },
		Muted = { fg = p.muted },
		Faint = { fg = p.faint },
		Border = { fg = p.border },
		Surface = { bg = p.surface },
		Selected = { bg = p.raised },
		SelectedBar = { fg = p.accent, bg = p.raised },
		Track = { fg = p.raised },
		Key = { fg = p.base, bg = p.accent, bold = true },
		KeyLabel = { fg = p.muted, bg = p.surface },
	}
	for _, state in ipairs({ "ok", "warn", "err", "info" }) do
		local name = state:sub(1, 1):upper() .. state:sub(2)
		defs[name] = { fg = p[state] }
		defs[name .. "Badge"] = { fg = p.base, bg = p[state], bold = true }
	end
	return defs
end

local shared = {} ---@type table<string, vim.api.keyset.highlight>

--- Whether a shared group is still what mochi set last: empty, or not changed
--- since. One the user or the colorscheme set is theirs, and stays.
local function ours(name)
	local hl = vim.api.nvim_get_hl(0, { name = name, link = false })
	if next(hl) == nil then
		return true
	end
	local last = shared[name]
	if not last then
		return false
	end
	local function num(v)
		return type(v) == "string" and tonumber(v:sub(2), 16) or v
	end
	return hl.fg == num(last.fg)
		and hl.bg == num(last.bg)
		and (hl.bold or false) == (last.bold or false)
end

--- Defines the groups every UI can use, mixed from the colorscheme, as
--- `Mochi` and a role: `MochiTitle`, `MochiMuted`, `MochiSurface`,
--- `MochiKey`, `MochiOkBadge` and the rest `mochi.util.theme` lists. Defined
--- again when the colorscheme changes, unless the user or the colorscheme set
--- one: that one is theirs.
---@package
function M.shared_theme()
	local function define()
		for name, def in pairs(roles(M.palette())) do
			name = "Mochi" .. name
			if ours(name) then
				vim.api.nvim_set_hl(0, name, def)
				shared[name] = def
			end
		end
	end
	vim.api.nvim_create_autocmd("ColorScheme", {
		group = vim.api.nvim_create_augroup("mochi.theme", { clear = true }),
		callback = define,
	})
	define()
end

--- Defines an app's own groups from `palette`, as `Mochi<name>.<group>`, and defines
--- them again when the colorscheme changes. The groups every UI shares are
--- already there, as `Mochi` and a role; `theme` is for what an app adds:
--- its accent, or groups of its own.
---
--- The groups are under mochi's prefix, so they do not touch another plugin's,
--- and a dot keeps the name apart from the group, so no app name runs into a
--- group of mochi or of another app: `Mochi.util.theme("Git")` defines
--- `MochiGit.Title`, `MochiGit.Key`, and so on. It defines the same roles as
--- the shared groups, with the accent of `opts`:
---
--- - Text: `Title` (accent, bold), `Accent`, `Text`, `Strong` (bold),
---   `Muted`, `Faint`.
--- - Surfaces: `Border`, `Surface`, `Selected`, `SelectedBar` (the accent on
---   the selected row, for a bar at its edge), `Track` (an empty bar).
--- - Keys: `Key` (a chip of the accent), `KeyLabel` (on the surface).
--- - States: `Ok`, `Warn`, `Err`, `Info`, and `OkBadge`, `WarnBadge`,
---   `ErrBadge`, `InfoBadge` (the base on the state).
---
--- `groups` adds groups of its own, or changes these, from the same palette.
--- Each app has its own groups, so apps do not change each other's; calling it
--- again with the same name replaces what the last call defined.
---
--- ```lua
--- Mochi.util.theme("Git", function(p)
---   return { Chip = { fg = p.text, bg = p.raised } }
--- end, { accent = "Constant" })
--- m.inline(" main ", "MochiGit.Chip")
--- ```
---@param name string the app's name, letters, digits and `_`: groups are `Mochi<name>.<group>`
---@param groups? fun(p: mochi.palette): table<string, vim.api.keyset.highlight>
---@param opts? mochi.palette.opts
---@return mochi.palette
function M.theme(name, groups, opts)
	assert(
		type(name) == "string" and name:match("^[%w_]+$"),
		"theme: the app's name is required, of letters, digits and `_`"
	)
	local function define()
		local p = M.palette(opts)
		local defs = roles(p)
		for group, def in pairs(groups and groups(p) or {}) do
			defs[group] = def
		end
		for group, def in pairs(defs) do
			vim.api.nvim_set_hl(0, "Mochi" .. name .. "." .. group, def)
		end
		return p
	end
	vim.api.nvim_create_autocmd("ColorScheme", {
		group = vim.api.nvim_create_augroup("mochi.theme." .. name, { clear = true }),
		callback = function()
			define()
		end,
	})
	return define()
end

return M
