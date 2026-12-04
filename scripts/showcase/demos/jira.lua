-- Jira sprint board, opened from the dashboard's Today tile: a kanban board
-- of the sprint's issues over the dimmed dashboard, with buttons that act on
-- the selected issue. Sample data, shared with the tile through `issues`.
--
-- Keys: h / l column, j / k issue, m / b move right / left, a assign to me,
-- c comment, w log work, o open in browser, <Esc> / q close.
local m = require("markup")
local T = require("demos.theme")
local ic = T.ic

local M = {}

M.COLUMNS = {
	{ id = "todo", label = "TO DO", hl = "XJiraTodo" },
	{ id = "prog", label = "IN PROGRESS", hl = "XJiraProg" },
	{ id = "review", label = "IN REVIEW", hl = "XJiraReview" },
	{ id = "done", label = "DONE", hl = "XJiraDone" },
}
M.PRIORITY = {
	high = { ic(0xf062), "Xred" },
	medium = { ic(0xf068), "Xyellow" },
	low = { ic(0xf063), "Xblue" },
}

--- The sprint's issues. `who` is "you" for the ones assigned to you.
function M.sample()
	return {
		{
			key = "MKP-151",
			title = "Text run cache",
			status = "todo",
			prio = "high",
			points = 5,
			who = "you",
		},
		{
			key = "MKP-133",
			title = "Font fallback",
			status = "todo",
			prio = "low",
			points = 2,
			who = "you",
		},
		{
			key = "MKP-160",
			title = "Theme tokens",
			status = "todo",
			prio = "medium",
			points = 3,
			who = "AL",
		},
		{
			key = "MKP-142",
			title = "Nav buttons",
			status = "prog",
			prio = "high",
			points = 3,
			who = "you",
		},
		{
			key = "MKP-149",
			title = "Slide easing",
			status = "prog",
			prio = "medium",
			points = 2,
			who = "JS",
		},
		{
			key = "MKP-138",
			title = "Picker row match",
			status = "review",
			prio = "medium",
			points = 3,
			who = "you",
		},
		{
			key = "MKP-127",
			title = "Agent recipes",
			status = "done",
			prio = "low",
			points = 1,
			who = "you",
		},
		{
			key = "MKP-120",
			title = "Canvas layers",
			status = "done",
			prio = "high",
			points = 8,
			who = "AL",
		},
	}
end

--- Share of the sprint's points that are done.
function M.progress(list)
	local done, total = 0, 0
	for _, i in ipairs(list) do
		total = total + i.points
		done = done + (i.status == "done" and i.points or 0)
	end
	return total > 0 and done / total or 0
end

local function column_index(id)
	for k, c in ipairs(M.COLUMNS) do
		if c.id == id then
			return k
		end
	end
end

local function in_column(list, id)
	local out = {}
	for _, i in ipairs(list) do
		if i.status == id then
			out[#out + 1] = i
		end
	end
	return out
end

--- Opens the board over the current screen.
---@param issues fun(v?: table): table signal of the issues, written as they move
function M.open(issues)
	local c = T.c
	local hl = function(name, v)
		vim.api.nvim_set_hl(0, name, v)
	end
	hl("JBoard", { fg = c.text, bg = c.mantle })
	hl("JBorder", { fg = c.blue, bg = c.mantle })
	hl("JTitle", { fg = c.crust, bg = c.blue, bold = true })
	hl("JCard", { fg = c.text, bg = c.base })
	hl("JCardSel", { fg = c.text, bg = c.surface0 })
	hl("JCardBorder", { fg = c.surface1, bg = c.mantle })
	hl("JCardBorderSel", { fg = c.blue, bg = c.mantle })
	hl("JWho", { fg = c.crust, bg = c.lavender, bold = true })
	hl("JWhoOther", { fg = c.crust, bg = c.overlay, bold = true })
	hl("JBtn", { fg = c.subtext, bg = c.surface0 })
	hl("JBtnKey", { fg = c.text, bg = c.surface1, bold = true })
	hl("JBtnHot", { fg = c.crust, bg = c.blue, bold = true })
	hl("JBtnHotKey", { fg = c.blue, bg = c.crust, bold = true })

	local col = m.signal(1)
	local row = m.signal(1)
	local toast = m.signal(nil)
	local hot = m.signal(nil) -- the button pressed last, lit for a moment
	local progress = m.animated(M.progress(issues()), { duration = 700, easing = "out_cubic" })
	m.effect(function()
		progress(M.progress(issues()))
	end)

	local function selected()
		local list = in_column(issues(), M.COLUMNS[col()].id)
		return list[math.min(row(), #list)]
	end

	local win = Markup.window({
		position = "float",
		relative = "editor",
		width = 120,
		height = 25,
		border = "rounded",
		title = " " .. ic(0xe75c) .. " Jira · MKP board ",
		title_pos = "center",
		enter = true,
		minimal = true,
		dim = 0.5,
		wo = {
			winhighlight = "NormalFloat:JBoard,MarkupNormal:JBoard,FloatBorder:JBorder,FloatTitle:JTitle",
		},
	})
	local view = Markup.view(win, { hide_cursor = true, press_key = false })

	local function Card(issue)
		local function lit()
			local s = selected()
			return s ~= nil and s.key == issue.key
		end
		local prio = M.PRIORITY[issue.prio]
		local function build(on)
			return m.block({
				border = "rounded",
				border_style = on and "JCardBorderSel" or "JCardBorder",
				style = on and "JCardSel" or "JCard",
				padding = { 0, 1 },
				m.flex({
					justify = "between",
					m.inline({ m.inline(prio[1] .. " ", prio[2]), m.inline(issue.key, "XJiraKey") }),
					m.inline(
						" " .. (issue.who == "you" and "KW" or issue.who) .. " ",
						issue.who == "you" and "JWho" or "JWhoOther"
					),
				}),
				m.flex({
					justify = "between",
					m.inline(issue.title, issue.status == "done" and "XDone" or "Xbtext"),
					m.inline(issue.points .. " pts", "XMuted"),
				}),
			})
		end
		return m.show(lit, build(true), build(false))
	end

	local function Column(k, spec)
		local list = m.memo(function()
			return in_column(issues(), spec.id)
		end)
		return m.block({
			grow = 1,
			basis = 0,
			m.flex({
				justify = "between",
				m.inline(" " .. spec.label .. " ", spec.hl),
				m.inline(function()
					return tostring(#list())
				end, function()
					return col() == k and "Xbblue" or "XMuted"
				end),
			}),
			m.each(list, function(i)
				return Card(i())
			end, {
				key = function(i)
					return i.key .. i.status
				end,
			}),
		})
	end

	local BUTTONS = {
		{ "m", ic(0xf061), "Move →", "right" },
		{ "b", ic(0xf060), "Move ←", "left" },
		{ "a", ic(0xf007), "Assign to me", "assign" },
		{ "c", ic(0xf075), "Comment", "comment" },
		{ "w", ic(0xf017), "Log work", "log" },
		{ "o", ic(0xf08e), "Open in browser", "open" },
	}

	local A = {}

	local function Buttons()
		local out = {}
		for k, b in ipairs(BUTTONS) do
			local on = function()
				return hot() == k
			end
			out[k] = m.button({
				on_press = function()
					A.press(k)
				end,
				style = function()
					return on() and "JBtnHot" or "JBtn"
				end,
				padding_left = 1,
				m.inline(b[2] .. " " .. b[3] .. " "),
				m.inline(" " .. b[1] .. " ", function()
					return on() and "JBtnHotKey" or "JBtnKey"
				end),
			})
		end
		return m.flex({ justify = "center", gap = 2, out })
	end

	local columns = {}
	for k, spec in ipairs(M.COLUMNS) do
		columns[k] = Column(k, spec)
	end

	view:render(m.block({
		style = "JBoard",
		padding = { 0, 2 },
		m.flex({
			justify = "between",
			margin_top = 1,
			m.inline({
				m.inline("Sprint 14", "Xbtext"),
				m.inline("  ·  Dec 1 – Dec 12  ·  ", "XMuted"),
				m.inline("3 days left", "Xpeach"),
			}),
			m.inline({
				m.progress({
					value = function()
						return progress()
					end,
					width = 30,
					style = "Xblue",
					track = "XTrack",
				}),
				m.inline(function()
					return ("  %d%% done"):format(math.floor(progress() * 100 + 0.5))
				end, "Xbblue"),
			}),
		}),
		m.flex({ gap = 2, margin_top = 1, height = 15, columns }),
		m.flex({
			justify = "center",
			m.inline(function()
				local s = selected()
				if not s then
					return ""
				end
				return ("%s  %s  ·  %s priority  ·  %d pts  ·  %s"):format(
					s.key,
					s.title,
					s.prio,
					s.points,
					s.who == "you" and "assigned to you" or ("assigned to " .. s.who)
				)
			end, "Xsubtext"),
		}),
		m.block({ margin_top = 1, Buttons() }),
		m.flex({
			justify = "center",
			margin_top = 1,
			m.inline("h/j/k/l select  ·  esc back to the dashboard", "XDim"),
		}),
		m.show(
			function()
				return toast() ~= nil
			end,
			m.block({
				position = "absolute",
				top = 12,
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

	-- Each toast clears only itself, not a newer one shown meanwhile.
	local toast_id = 0
	local function flash(text)
		toast_id = toast_id + 1
		local id = toast_id
		toast(text)
		T.after(1500, function()
			if toast_id == id then
				toast(nil)
			end
		end)
	end

	--- Moves the selected issue `d` columns, keeping it selected.
	local function move(d)
		local s = selected()
		if not s then
			return
		end
		local to = column_index(s.status) + d
		if to < 1 or to > #M.COLUMNS then
			return
		end
		local list = vim.deepcopy(issues())
		for _, i in ipairs(list) do
			if i.key == s.key then
				i.status = M.COLUMNS[to].id
			end
		end
		issues(list)
		col(to)
		for k, i in ipairs(in_column(list, M.COLUMNS[to].id)) do
			if i.key == s.key then
				row(k)
			end
		end
		flash(ic(0xf00c) .. "  " .. s.key .. " moved to " .. M.COLUMNS[to].label:lower())
	end

	function A.press(k)
		hot(k)
		T.after(350, function()
			if hot() == k then
				hot(nil)
			end
		end)
		local action, s = BUTTONS[k][4], selected()
		if action == "right" then
			move(1)
		elseif action == "left" then
			move(-1)
		elseif action == "assign" and s then
			local list = vim.deepcopy(issues())
			for _, i in ipairs(list) do
				if i.key == s.key then
					i.who = "you"
				end
			end
			issues(list)
			flash(ic(0xf007) .. "  " .. s.key .. " assigned to you")
		elseif action == "comment" and s then
			flash(ic(0xf075) .. "  Commenting on " .. s.key)
		elseif action == "log" and s then
			flash(ic(0xf017) .. "  Logged 1h on " .. s.key)
		elseif action == "open" and s then
			flash(ic(0xf08e) .. "  Opened " .. s.key .. " in the browser")
		end
	end
	function A.select(dc, dr)
		col(math.max(1, math.min(#M.COLUMNS, col() + dc)))
		local n = #in_column(issues(), M.COLUMNS[col()].id)
		row(math.max(1, math.min(math.max(n, 1), (dc ~= 0 and 1 or row()) + dr)))
	end
	M.actions = A

	local map = function(lhs, fn)
		vim.keymap.set("n", lhs, fn, { buffer = win.buf, nowait = true })
	end
	map("h", function()
		A.select(-1, 0)
	end)
	map("l", function()
		A.select(1, 0)
	end)
	map("j", function()
		A.select(0, 1)
	end)
	map("k", function()
		A.select(0, -1)
	end)
	for k, b in ipairs(BUTTONS) do
		map(b[1], function()
			A.press(k)
		end)
	end
	map("<Esc>", function()
		win:close()
	end)
	map("q", function()
		win:close()
	end)
	return view
end

return M
