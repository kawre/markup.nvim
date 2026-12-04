-- Git TUI: changes to stage, branches, the commit graph and a diff preview.
-- The graph comes from `git log --graph --all`; the working tree from
-- `git status --porcelain` (or demo files with `opts.demo_status`).
local m = require("markup")
local T = require("demos.theme")
local ic = T.ic

local M = {}

local REPO = vim.env.MARKUP_REPO or vim.fn.getcwd()
local LANES = { "Xmauve", "Xblue", "Xpeach", "Xteal", "Xpink", "Xyellow", "Xgreen", "Xsky" }

local function git(args)
	return vim.fn.systemlist(vim.list_extend({ "git", "-C", REPO }, args))
end

--- The repository's name, from its `origin` remote, or its folder.
local function repo_name()
	local url = git({ "remote", "get-url", "origin" })[1] or REPO
	return (url:gsub("%.git$", ""):match("[^/:]+$"))
end

--- The commit graph of `revs`, every branch by default.
function M.read_log(n, revs)
	local args =
		{ "log", "--graph", "--date-order", "-" .. n, "--format=%x01%h%x01%ar%x01%s%x01%D" }
	vim.list_extend(args, revs or { "--all" })
	local out = {}
	for _, line in ipairs(git(args)) do
		local graph, hash, ago, subject, refs =
			line:match("^([^\1]*)\1([^\1]*)\1([^\1]*)\1([^\1]*)\1(.*)$")
		if not graph then
			graph = line
		end
		local r = {}
		for ref in (refs or ""):gmatch("[^,]+") do
			ref = vim.trim(ref)
			if ref ~= "" and not ref:match("^tag:") then
				r[#r + 1] = ref
			end
		end
		out[#out + 1] = {
			graph = graph,
			hash = hash,
			ago = ago and ago:gsub(" ago", "")
				:gsub(" days?", "d")
				:gsub(" hours?", "h")
				:gsub(" weeks?", "w")
				:gsub(" minutes?", "m"),
			subject = subject,
			refs = r,
		}
	end
	return out
end

local DEMO_FILES = {
	{ path = "lua/markup/dashboard.lua", status = "A", staged = false, add = 248, del = 0 },
	{ path = "lua/markup/view/card.lua", status = "A", staged = false, add = 61, del = 0 },
	{ path = "lua/markup/init.lua", status = "M", staged = false, add = 12, del = 3 },
	{ path = "lua/markup/playground.lua", status = "M", staged = false, add = 25, del = 0 },
	{ path = "README.md", status = "M", staged = true, add = 18, del = 2 },
	{ path = "tests/test_dashboard.lua", status = "A", staged = false, add = 94, del = 0 },
}

-- A hunk of the diff: the sign, then the code, colored by tree-sitter.
local DIFF_HEADER = "@@ -17,6 +17,18 @@ local M = {}"
local DIFF = {
	{ " ", "M.signal = reactive.signal" },
	{ "+", "--- Opens the welcome dashboard." },
	{ "+", "function M.dashboard(opts)" },
	{ "+", "  return require(\"markup.dashboard\").open(opts)" },
	{ "+", "end" },
	{ "-", "M.effect = reactive.effect" },
}
local SIGN =
	{ ["+"] = { "Xgreen", "XDiffAdd" }, ["-"] = { "Xred", "XDiffDel" }, [" "] = { "XMuted" } }

local STATUS_HL = { M = "Xyellow", A = "Xgreen", D = "Xred", ["?"] = "Xteal" }

local function GraphRow(c, selected)
	local spans = {}
	local col = 0
	for ch in c.graph:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
		local lane = math.floor(col / 2) % #LANES + 1
		local glyph = ({
			["*"] = "●",
			["|"] = "│",
			["/"] = "╱",
			["\\"] = "╲",
			["_"] = "─",
		})[ch] or ch
		spans[#spans + 1] =
			m.inline(glyph, ch == "*" and ("Xb" .. LANES[lane]:sub(2)) or LANES[lane])
		col = col + 1
	end
	if not c.hash then
		return m.block({ m.inline(spans), white_space = "nowrap" })
	end
	local refs = {}
	for _, r in ipairs(c.refs) do
		local hl = r:match("^HEAD") and "Xbggreen"
			or r:match("^origin/") and "Xbgblue"
			or "Xbgpeach"
		local label = r:gsub("HEAD %-> ", ic(0xe0a0) .. " ")
		refs[#refs + 1] = m.inline(" " .. label .. " ", hl)
		refs[#refs + 1] = m.inline(" ")
	end
	return m.flex({
		style = function()
			return selected() and "XSel" or nil
		end,
		gap = 1,
		m.inline({ m.inline(spans), m.inline(c.hash, "Xyellow") }),
		m.block({
			white_space = "nowrap",
			overflow_x = "hidden",
			text_overflow = "…",
			grow = 1,
			basis = 0,
			m.inline(refs),
			m.inline(c.subject, function()
				return selected() and "Xbtext" or "Xsubtext"
			end),
		}),
		m.inline(c.ago .. " ", "XMuted"),
	})
end

function M.open(opts)
	opts = opts or {}
	T.setup()
	local view, win = T.screen({ snap = false })
	local files = m.signal(vim.deepcopy(opts.files or DEMO_FILES))
	local log = m.signal(M.read_log(opts.log_n or 40, opts.revs))
	local sel = m.signal(1)
	local focus = m.signal("files")
	local csel = m.signal(1)
	local popup = m.signal(false)
	local message = m.signal("")
	local toast = m.signal(nil)
	local new_hash = m.signal(nil)
	local staged_n = m.memo(function()
		local n = 0
		for _, f in ipairs(files()) do
			n = n + (f.staged and 1 or 0)
		end
		return n
	end)

	-- the file list ordered staged first; `sel` indexes into it
	local function ordered()
		local s, u = {}, {}
		for _, f in ipairs(files()) do
			table.insert(f.staged and s or u, f)
		end
		return s, u
	end

	local function FileRow(f, idx)
		return m.flex({
			style = function()
				return focus() == "files" and sel() == idx() and "XSel" or nil
			end,
			justify = "between",
			m.inline({
				m.inline(function()
					return focus() == "files" and sel() == idx() and "▌" or " "
				end, "XSelBar"),
				m.inline(" " .. f.status .. " ", STATUS_HL[f.status]),
				m.inline(f.path:match("^(.*/)") or "", "XMuted"),
				m.inline(vim.fn.fnamemodify(f.path, ":t"), f.staged and "Xbgreen" or "Xtext"),
			}),
			m.inline({
				m.inline("+" .. f.add, "Xgreen"),
				m.inline(f.del > 0 and (" -" .. f.del) or "", "Xred"),
				m.inline(" "),
			}),
		})
	end

	local function Changes()
		local staged = m.memo(function()
			return (ordered())
		end)
		local unstaged = m.memo(function()
			local _, u = ordered()
			return u
		end)
		return T.card(m, "Changes", ic(0xf440), "Xpeach", {
			m.block({
				m.inline(ic(0xf00c) .. " Staged ", "Xbgreen"),
				m.inline(function()
					return "(" .. #staged() .. ")"
				end, "XMuted"),
			}),
			m.each(staged, function(f, i)
				return FileRow(f(), i)
			end, {
				key = function(f)
					return f.path
				end,
			}),
			m.newl(),
			m.block({
				m.inline(ic(0xf040) .. " Unstaged ", "Xbyellow"),
				m.inline(function()
					return "(" .. #unstaged() .. ")"
				end, "XMuted"),
			}),
			m.each(unstaged, function(f, i)
				return FileRow(f(), function()
					return i() + #staged()
				end)
			end, {
				key = function(f)
					return f.path
				end,
			}),
		}, { width = 46 })
	end

	local function Branches()
		local list = {
			{ "master", "↑1", true },
			{ "feat/dashboard", "↑3 ↓1", false },
			{ "feat/canvas-ui", "", false },
			{ "fix/picker-match", "↓2", false },
		}
		local rows = {}
		for _, b in ipairs(list) do
			rows[#rows + 1] = m.flex({
				justify = "between",
				m.inline({
					m.inline(b[3] and (" " .. ic(0xf00c) .. " ") or "   ", "Xgreen"),
					m.inline(ic(0xe0a0) .. " " .. b[1], b[3] and "Xbgreen" or "Xsubtext"),
				}),
				m.inline(b[2] .. " ", "XMuted"),
			})
		end
		return T.card(m, "Branches", ic(0xe725), "Xmauve", rows, { width = 46, margin_top = 0 })
	end

	local function Graph()
		local visible = m.memo(function()
			local l = log()
			local out = {}
			for i = 1, math.min(#l, 11) do
				out[i] = l[i]
			end
			return out
		end)
		return T.card(m, "Commit graph", ic(0xf417), "Xblue", {
			m.each(visible, function(c, i)
				return GraphRow(c(), function()
					return focus() == "log" and csel() == i()
				end)
			end, {
				key = function(c)
					return (c.hash or tostring(c)) .. table.concat(c.refs or {}, ",")
				end,
			}),
		}, {
			grow = 1,
			basis = 0,
			overflow_x = "hidden",
			badge = m.inline(repo_name(), "XMuted"),
		})
	end

	local function Diff()
		local lines = { m.block({ DIFF_HEADER, style = "Xsky", white_space = "nowrap" }) }
		for _, d in ipairs(DIFF) do
			local sign = SIGN[d[1]]
			lines[#lines + 1] = m.flex({
				style = sign[2],
				white_space = "nowrap",
				overflow_x = "hidden",
				m.inline({ " " .. d[1] .. "  ", style = sign[1] }),
				m.code({ d[2], lang = "lua" }, sign[2] or "Xtext"),
			})
		end
		return T.card(m, "lua/markup/init.lua", ic(0xf440), "Xyellow", lines, {
			overflow_x = "hidden",
			badge = m.inline({ m.inline("+12 ", "Xgreen"), m.inline("-3", "Xred") }),
		})
	end

	local function TopBar()
		return m.flex({
			justify = "between",
			style = "XCard",
			padding = { 0, 1 },
			m.inline({
				m.inline(" " .. ic(0xe702) .. " ", "Xbgpeach"),
				m.inline("  markup.nvim  ", "Xbtext"),
				m.inline(ic(0xe0a0) .. " master ", "Xbmauve"),
				m.inline(" ↑1 ", "Xgreen"),
				m.inline(function()
					return "  " .. staged_n() .. " staged"
				end, "XMuted"),
			}),
			m.inline({
				m.inline(" Status ", "Xbgmauve"),
				m.inline("  Log  ", "Xsubtext"),
				m.inline("  Stash  ", "Xsubtext"),
				m.inline("  Remotes ", "Xsubtext"),
			}),
		})
	end

	local function KeyBar()
		local keys = {
			{ "space", "stage" },
			{ "a", "stage all" },
			{ "c", "commit" },
			{ "P", "push" },
			{ "tab", "focus" },
			{ "q", "quit" },
		}
		local spans = {}
		for _, k in ipairs(keys) do
			spans[#spans + 1] = m.inline(" " .. k[1] .. " ", "XKeyDim")
			spans[#spans + 1] = m.inline(" " .. k[2] .. "   ", "XMuted")
		end
		return m.flex({ justify = "center", m.inline(spans) })
	end

	local function Popup()
		return m.block({
			position = "absolute",
			top = 9,
			left = 33,
			width = 60,
			z = 10,
			border = "rounded",
			border_style = "Xmauve",
			style = "XCard",
			padding = { 0, 1 },
			m.block({
				m.inline(ic(0xf417) .. " ", "Xmauve"),
				m.inline("Commit message", "XCardTitle"),
				m.inline(function()
					return "   " .. staged_n() .. " files staged"
				end, "XMuted"),
			}),
			m.newl(),
			m.block({
				m.inline("❯ ", "Xbgreen"),
				m.inline(message, "Xtext"),
				m.frames({ "█", " " }, { interval = 450, style = "Xmauve" }),
			}),
			m.newl(),
			m.flex({
				justify = "end",
				m.inline({
					m.inline(" enter ", "XKey"),
					m.inline(" commit  ", "XMuted"),
					m.inline(" esc ", "XKeyDim"),
					m.inline(" cancel", "XMuted"),
				}),
			}),
		})
	end

	view:render(m.block({
		TopBar(),
		m.flex({
			gap = 1,
			padding = { 0, 1 },
			m.block({ Changes(), Branches() }),
			m.block({ grow = 1, basis = 0, overflow_x = "hidden", Graph(), Diff() }),
		}),
		KeyBar(),
		m.show(popup, Popup()),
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

	-- actions, bound to keys and exposed for scripting
	local A = {}
	function A.move(d)
		if focus() == "files" then
			sel(math.max(1, math.min(#files(), sel() + d)))
		else
			csel(math.max(1, math.min(11, csel() + d)))
		end
	end
	function A.stage()
		local s, u = ordered()
		local all = vim.list_extend(vim.list_extend({}, s), u)
		local f = all[sel()]
		if not f then
			return
		end
		local next_files = vim.deepcopy(files())
		for _, nf in ipairs(next_files) do
			if nf.path == f.path then
				nf.staged = not nf.staged
			end
		end
		files(next_files)
	end
	function A.commit()
		popup(true)
		message("")
	end
	function A.type(text, cps)
		local i = 0
		local stop
		stop = T.every(math.floor(1000 / (cps or 22)), function()
			i = i + 1
			message(vim.fn.strcharpart(text, 0, i))
			if i >= vim.fn.strchars(text) then
				stop()
			end
		end)
	end
	function A.confirm()
		popup(false)
		local l = log()
		local head = {
			graph = "* ",
			hash = "e7c19a2",
			ago = "now",
			subject = message(),
			refs = { "HEAD -> master" },
		}
		for _, c in ipairs(l) do
			for k = #c.refs, 1, -1 do
				if c.refs[k] == "HEAD -> master" or c.refs[k] == "master" then
					table.remove(c.refs, k)
				end
			end
		end
		table.insert(l, 1, head)
		local kept = {}
		for _, f in ipairs(files()) do
			if not f.staged then
				kept[#kept + 1] = f
			end
		end
		files(kept)
		sel(1)
		log(vim.deepcopy(l))
		focus("log")
		csel(1)
		toast(ic(0xf00c) .. " Committed e7c19a2")
		T.after(2200, function()
			toast(nil)
		end)
	end
	function A.focus()
		focus(focus() == "files" and "log" or "files")
	end
	M.actions = A

	local buf = win.buf
	local map = function(lhs, fn)
		vim.keymap.set("n", lhs, fn, { buffer = buf, nowait = true })
	end
	map("j", function()
		A.move(1)
	end)
	map("k", function()
		A.move(-1)
	end)
	map("<Space>", A.stage)
	map("c", A.commit)
	map("<Tab>", A.focus)
	return view
end

return M
