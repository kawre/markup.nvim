-- A picture of a UI as Neovim really draws it: the script runs in a child
-- `nvim --embed`, this attaches to it as its UI, the way a terminal does, and
-- keeps the grid it receives, with every window, border, float and color, then
-- writes it as a page, and as a PNG when a browser is installed to take it.

local uv = vim.uv or vim.loop

---@class mochi.devkit.screenshot.opts
---@field script string Lua file the child runs to open the UI
---@field out? string where to write the page (`.html`), a temporary file when not given
---@field png? string|boolean also write a PNG, through a headless Chromium or Firefox: a path, or `true` for `out` with `.png`
---@field columns? integer width of the screen (100)
---@field lines? integer height of the screen (30)
---@field keys? string keys to type after the script, as `nvim_input` takes them
---@field wait? integer ms to wait after the script and the keys, for timers and animations (300)
---@field args? string[] arguments for the child after `--embed`: none loads the user's config; `{ "-u", "NONE", "--cmd", "set rtp+=." }` loads a plugin repository alone
---@field font_size? integer px, for the page (16)
---@field font? string CSS font family put first on the page, such as the terminal's (`"Iosevka Nerd Font Mono"`); a monospaced Nerd Font is best, so icons keep to their cells
---@field browser? string the browser that takes the PNG, a name on PATH or a path: Firefox when its file name says so, Chromium's arguments otherwise. `$CHROME_BIN` when not given, then the first of chromium, chromium-browser, google-chrome, google-chrome-stable and firefox on PATH

---@class mochi.devkit.screenshot.result
---@field html string the page
---@field png? string the PNG, when one was asked for and written
---@field text string[] the screen as text, a line a row
---@field errors string[] errors the child reported, such as one from the script

local function hex(n)
	return ("#%06x"):format(n)
end

--- The HTML of one cell's character. A character outside ASCII may come from
--- another font, as an icon does, and be wider or narrower than a cell: it is
--- held to its cells, one, or two for a wide one. Box drawing (U+2500 to
--- U+257F) is shorter than a row in most fonts, which leaves gaps in a border:
--- it is stretched to the row, as a terminal does.
local function escape(char, wide)
	if not char:find("[\128-\255]") then
		return (char:gsub("[&<>]", { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;" }))
	end
	local tag = char:find("^\226[\148\149][\128-\191]$") and "x" or "y"
	return ("<%s%s>%s</%s>"):format(tag, wide and " class=\"w\"" or "", char, tag)
end

--- The CSS of one cell's attributes.
local function css(attr, defaults)
	attr = attr or {}
	local fg = attr.foreground or defaults.fg
	local bg = attr.background or defaults.bg
	if attr.reverse then
		fg, bg = bg, fg
	end
	local out = { "color:" .. hex(fg), "background:" .. hex(bg) }
	if attr.bold then
		out[#out + 1] = "font-weight:bold"
	end
	if attr.italic then
		out[#out + 1] = "font-style:italic"
	end
	local lines = {}
	if
		attr.underline
		or attr.undercurl
		or attr.underdouble
		or attr.underdotted
		or attr.underdashed
	then
		lines[#lines + 1] = "underline"
	end
	if attr.strikethrough then
		lines[#lines + 1] = "line-through"
	end
	if #lines > 0 then
		out[#out + 1] = "text-decoration:" .. table.concat(lines, " ")
		if attr.undercurl then
			out[#out + 1] = "text-decoration-style:wavy"
		end
		if attr.special then
			out[#out + 1] = "text-decoration-color:" .. hex(attr.special)
		end
	end
	return table.concat(out, ";")
end

--- The fonts of the page, first that is installed wins for each character.
--- Monospaced Nerd Fonts come first, so an icon is drawn one cell wide from the
--- same kind of font as the text; `Symbols Nerd Font Mono` has icons alone, and
--- the text falls through it to the next.
local FONTS = table.concat({
	"'JetBrainsMono Nerd Font Mono'",
	"'CaskaydiaCove Nerd Font Mono'",
	"'FiraCode Nerd Font Mono'",
	"'MesloLGS Nerd Font Mono'",
	"'Symbols Nerd Font Mono'",
	"'JetBrains Mono'",
	"'DejaVu Sans Mono'",
	"Menlo",
	"Consolas",
	"monospace",
}, ",")

local function page(grid, hl, defaults, font_size, font)
	local rows = {}
	for _, row in ipairs(grid) do
		-- A run is placed at its column and held to its cells. Text advances a
		-- little more than 1ch in a browser, so runs that follow each other
		-- would drift by a pixel from row to row, and a border with them.
		local spans, run, id, from = {}, {}, nil, 0
		local function close(to)
			if #run > 0 then
				spans[#spans + 1] = ("<span style=\"left:%dch;width:%dch;%s\">%s</span>"):format(
					from,
					to - from,
					css(hl[id], defaults),
					table.concat(run)
				)
			end
			run, from = {}, to
		end
		for c, cell in ipairs(row) do
			-- The second cell of a wide character is empty: the first covers it.
			if cell[1] ~= "" then
				if cell[2] ~= id then
					close(c - 1)
					id = cell[2]
				end
				run[#run + 1] = escape(cell[1], row[c + 1] and row[c + 1][1] == "")
			end
		end
		close(#row)
		rows[#rows + 1] = "<div>" .. table.concat(spans) .. "</div>"
	end
	return table.concat({
		"<!DOCTYPE html>",
		"<html><head><meta charset=\"utf-8\"><style>",
		("html,body{margin:0;background:%s}"):format(hex(defaults.bg)),
		("main{display:inline-block;padding:8px;font:%dpx/1.15 %s}"):format(
			font_size,
			font and ("'%s',%s"):format(font:gsub("['\"<>{};]", ""), FONTS) or FONTS
		),
		("div{position:relative;width:%dch;white-space:pre;height:1.15em}"):format(
			#(grid[1] or {})
		),
		"span{position:absolute;top:0;height:1.15em}",
		"x,y{display:inline-block;width:1ch;height:1.15em;overflow:hidden;text-align:center;vertical-align:top}",
		"x{transform:scaleY(1.35)}",
		".w{width:2ch}",
		"</style></head><body><main>",
		table.concat(rows, "\n"),
		"</main></body></html>",
	}, "\n")
end

--- The arguments that make `name` take a screenshot: Firefox's when its file
--- name says Firefox, Chromium's otherwise.
local function browser_cmd(name, url, png, width, height)
	if vim.fs.basename(name):match("firefox") then
		return {
			name,
			"--headless",
			"--screenshot",
			png,
			"--window-size",
			("%d,%d"):format(width, height),
			url,
		}
	end
	return {
		name,
		"--headless",
		"--disable-gpu",
		"--hide-scrollbars",
		"--screenshot=" .. png,
		("--window-size=%d,%d"):format(width, height),
		url,
	}
end

--- A headless browser that can take a screenshot, and the arguments for it:
--- `choice`, then `$CHROME_BIN`, then the first Chromium or Firefox on PATH.
---@return string[]? cmd, string? err
local function browser(choice, html, png, width, height)
	local url = "file://" .. html
	choice = choice or vim.env.CHROME_BIN
	if choice and choice ~= "" then
		if vim.fn.executable(choice) ~= 1 then
			return nil, ("browser %s is not executable"):format(choice)
		end
		return browser_cmd(choice, url, png, width, height)
	end
	for _, name in ipairs({
		"chromium",
		"chromium-browser",
		"google-chrome",
		"google-chrome-stable",
		"firefox",
	}) do
		if vim.fn.executable(name) == 1 then
			return browser_cmd(name, url, png, width, height)
		end
	end
	return nil, "no Chromium or Firefox to take the PNG; open the page instead"
end

--- Runs `opts.script` in a child Neovim and writes what its screen shows.
---
--- ```lua
--- Mochi.devkit.screenshot({ script = "/tmp/open_ui.lua", out = "/tmp/ui.html", png = true })
--- ```
---@param opts mochi.devkit.screenshot.opts
---@return mochi.devkit.screenshot.result
local function screenshot(opts)
	assert(opts and opts.script, "screenshot: `script` is required")
	local script = vim.fn.fnamemodify(opts.script, ":p")
	assert(vim.fn.filereadable(script) == 1, "screenshot: no file " .. script)
	local columns, lines = opts.columns or 100, opts.lines or 30
	local out = vim.fn.fnamemodify(opts.out or (vim.fn.tempname() .. ".html"), ":p")

	local grid = {}
	local function clear(w, h)
		grid = {}
		for r = 1, h do
			grid[r] = {}
			for c = 1, w do
				grid[r][c] = { " ", 0 }
			end
		end
	end
	clear(columns, lines)
	local hl = { [0] = {} } ---@type table<integer, table>
	local defaults = { fg = 0xffffff, bg = 0x000000 }
	local errors = {} ---@type string[]
	local flushes = 0
	local replies = {} ---@type table<integer, boolean>

	local function redraw(batches)
		for _, batch in ipairs(batches) do
			local name = batch[1]
			for i = 2, #batch do
				local a = batch[i]
				if name == "grid_resize" then
					clear(a[2], a[3])
				elseif name == "grid_clear" then
					clear(#(grid[1] or {}), #grid)
				elseif name == "default_colors_set" then
					defaults.fg, defaults.bg = a[1], a[2]
				elseif name == "hl_attr_define" then
					hl[a[1]] = a[2]
				elseif name == "grid_line" then
					local row, col, id = grid[a[2] + 1], a[3] + 1, 0
					for _, cell in ipairs(a[4]) do
						if cell[2] ~= nil and cell[2] ~= vim.NIL then
							id = cell[2]
						end
						local rep = (cell[3] ~= nil and cell[3] ~= vim.NIL) and cell[3] or 1
						for _ = 1, rep do
							if row and row[col] then
								row[col] = { cell[1], id }
							end
							col = col + 1
						end
					end
				elseif name == "grid_scroll" then
					local top, bot, left, right, rows = a[2] + 1, a[3], a[4] + 1, a[5], a[6]
					local from, to, step = top, bot - rows, 1
					if rows < 0 then
						from, to, step = bot, top - rows, -1
					end
					for r = from, to, step do
						for c = left, right do
							grid[r][c] = grid[r + rows][c]
						end
					end
				elseif name == "flush" then
					flushes = flushes + 1
				end
			end
		end
	end

	local stdin, stdout = assert(uv.new_pipe()), assert(uv.new_pipe())
	local args = vim.list_extend({ "--embed" }, opts.args or {})
	local handle = uv.spawn(
		vim.v.progpath,
		{ args = args, stdio = { stdin, stdout, nil } },
		function() end
	)
	assert(handle, "screenshot: could not start " .. vim.v.progpath)

	local id = 0
	local function request(method, ...)
		id = id + 1
		stdin:write(vim.mpack.encode({ 0, id, method, { ... } }))
		return id
	end

	local unpack = vim.mpack.Unpacker()
	stdout:read_start(function(_, data)
		if not data then
			return
		end
		local pos = 1
		while pos <= #data do
			local msg
			msg, pos = unpack(data, pos)
			if msg == nil then
				break
			end
			if msg[1] == 2 and msg[2] == "redraw" then
				redraw(msg[3])
			elseif msg[1] == 1 then
				replies[msg[2]] = true
				if msg[3] ~= nil and msg[3] ~= vim.NIL then
					errors[#errors + 1] = type(msg[3]) == "table" and tostring(msg[3][2])
						or tostring(msg[3])
				end
			elseif msg[1] == 0 then
				-- The child asks something only a real UI answers: say nothing.
				stdin:write(vim.mpack.encode({ 1, msg[2], vim.NIL, vim.NIL }))
			end
		end
	end)

	local function wait_for(reply, ms)
		vim.wait(ms or 10000, function()
			return replies[reply] == true
		end, 5)
	end

	local ok, err = pcall(function()
		wait_for(request("nvim_ui_attach", columns, lines, { rgb = true, ext_linegrid = true }))
		wait_for(request("nvim_command", "luafile " .. vim.fn.fnameescape(script)), 30000)
		if opts.keys then
			wait_for(request("nvim_input", opts.keys))
		end
		vim.wait(opts.wait or 300, function()
			return false
		end, 5)
		-- A frame drawn after the wait, so the grid is whole.
		local seen = flushes
		wait_for(request("nvim_command", "redraw"))
		vim.wait(1000, function()
			return flushes > seen
		end, 5)
	end)

	stdout:read_stop()
	pcall(function()
		stdin:write(vim.mpack.encode({ 2, "nvim_command", { "qa!" } }))
	end)
	vim.wait(100, function()
		return false
	end)
	if not handle:is_closing() then
		handle:kill("sigkill")
		handle:close()
	end
	stdin:close()
	stdout:close()
	if not ok then
		error(err, 0)
	end

	local font_size = opts.font_size or 16
	vim.fn.mkdir(vim.fn.fnamemodify(out, ":h"), "p")
	vim.fn.writefile(vim.split(page(grid, hl, defaults, font_size, opts.font), "\n"), out)

	local result = { html = out, errors = errors, text = {} } ---@type mochi.devkit.screenshot.result
	for r, row in ipairs(grid) do
		local chars = {}
		for c, cell in ipairs(row) do
			chars[c] = cell[1]
		end
		result.text[r] = table.concat(chars)
	end

	if opts.png then
		local png = type(opts.png) == "string"
				and vim.fn.fnamemodify(opts.png --[[@as string]], ":p")
			or (out:gsub("%.html?$", "") .. ".png")
		-- A monospace cell is about 0.6em wide and the line 1.15em, plus the padding.
		local width = math.ceil(columns * font_size * 0.6) + 16
		local height = math.ceil(lines * font_size * 1.15) + 16
		local cmd, err = browser(opts.browser, out, png, width, height)
		if not cmd then
			errors[#errors + 1] = err
		else
			vim.fn.delete(png)
			vim.system(cmd, { text = true }):wait(60000)
			if vim.fn.filereadable(png) == 1 then
				result.png = png
			else
				errors[#errors + 1] = "the browser wrote no PNG: " .. table.concat(cmd, " ")
			end
		end
	end
	return result
end

return screenshot
