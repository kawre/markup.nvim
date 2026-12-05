---@module 'mini.test'

-- scripts/docs.lua: params written as inline tables come from the source, as
-- lua-language-server's view of them changes from run to run and drops the
-- `?` of their fields, which made the Docs workflow commit them back and forth.

local new_set = MiniTest.new_set
local eq = MiniTest.expect.equality

local docs = dofile("scripts/docs.lua")

local function read(path)
	local file = assert(io.open(path, "rb"))
	local text = file:read("*a")
	file:close()
	return text
end

local T = new_set()

T["table_params"] = new_set()

T["table_params"]["reads inline tables with generics as <T>"] = function()
	local lines = {
		"--- Mounts a row per key.",
		"---@generic T",
		"---@param list fun(): T[]",
		"---@param opts? { key?: fun(item: T): any } how rows are told apart",
		"function M.each(list, opts)",
	}
	eq(docs.table_params(lines, 5), { opts = "{ key?: fun(item: <T>): any }" })
end

T["table_params"]["keeps a union and a generic with a parent"] = function()
	local lines = {
		"local x = 1",
		"---@generic T : table",
		"---@param a? vim.keymap.set.Opts|{ mode?: string }",
		"---@param b { items: T[], table: table }",
		"function M.f(a, b)",
	}
	eq(docs.table_params(lines, 5), {
		a = "vim.keymap.set.Opts|{ mode?: string }",
		b = "{ items: <T>[], table: table }",
	})
end

T["source_tables"] = new_set()

T["source_tables"]["puts back the fields lua-language-server made required"] = function()
	local params = { opts = "{ key?: fun(item: <T>): any }" }
	local expected = "function mochi.each(list: fun():<T>[], opts?: { key?: fun(item: <T>): any })"
	-- Both views lua-language-server gives, depending on the run.
	for _, view in ipairs({ "{ key: (fun(item: <T>):any)? }?", "{ key: fun(item: <T>):any }?" }) do
		local signature = "function mochi.each(list: fun():<T>[], opts?: "
			.. view:gsub("%?$", "")
			.. ")"
		local args = { { name = "list", view = "fun():<T>[]" }, { name = "opts", view = view } }
		eq(docs.source_tables(signature, args, params), expected)
	end
end

T["source_tables"]["matches a union lua-language-server puts in brackets"] = function()
	local signature =
		"function mochi.use_key(lhs: string, opts?: vim.keymap.set.Opts|{ mode: string })"
	local args = {
		{ name = "lhs", view = "string" },
		{ name = "opts", view = "(vim.keymap.set.Opts|{ mode: string })?" },
	}
	eq(
		docs.source_tables(signature, args, { opts = "vim.keymap.set.Opts|{ mode?: string }" }),
		"function mochi.use_key(lhs: string, opts?: vim.keymap.set.Opts|{ mode?: string })"
	)
end

T["source_tables"]["fails rather than keep an unstable view"] = function()
	local args = { { name = "opts", view = "{ other: number }?" } }
	MiniTest.expect.error(function()
		docs.source_tables(
			"function f(opts?: { key: number })",
			args,
			{ opts = "{ key?: number }" }
		)
	end, "no param opts")
end

T["generated docs show mochi.each's key as optional"] = function()
	local line = "opts?: { key?: fun(item: <T>): any })"
	for _, path in ipairs({
		"docs/api/elements.md",
		"skills/mochi/reference/elements.md",
		"doc/mochi.txt",
	}) do
		local each = read(path):match("function mochi%.each%(([^\n]*)") or ""
		eq({ path, vim.endswith(each, line) }, { path, true })
	end
end

-- An agent believes the skill's list of tags: a tag it leaves out, as
-- `m.input` was, reads as one that does not exist.
T["the skill names every function of require('mochi')"] = function()
	local skill = read("scripts/skill.md")
	local names = {}
	for _, module in ipairs({ require("mochi"), require("mochi.factory.element") }) do
		for name, value in pairs(module) do
			-- `setup` is for the plugin manager, and `call` is what the tags use.
			if type(value) == "function" and name ~= "setup" and name ~= "call" then
				names[name] = true
			end
		end
	end
	local missing = {}
	for name in pairs(names) do
		if
			not skill:find("`m." .. name .. "`", 1, true)
			and not skill:find("m." .. name .. "(", 1, true)
		then
			missing[#missing + 1] = name
		end
	end
	table.sort(missing)
	eq(missing, {})
	eq(names.input, true)
end

T["the props of m.input and m.canvas go with the elements"] = function()
	for _, class in ipairs({ "mochi.input.props", "mochi.input.handle", "mochi.canvas.props" }) do
		eq({ class, docs.topic_of(class).file }, { class, "elements" })
	end
	-- What an input does once mounted is not for plugins built on mochi.
	eq(docs.topic_of("mochi.view.input.instance").file, "internals")
	eq(docs.topic_of("mochi.view").file, "view")
end

T["plain"] = new_set()

T["plain"]["drops the function form a prop takes as well"] = function()
	eq(docs.plain("integer|fun(): integer"), "integer")
	eq(docs.plain("mochi.align|fun(): mochi.align"), "mochi.align")
	eq(docs.plain("mochi.border|false|fun(): (mochi.border|false)?"), "mochi.border|false")
	eq(docs.plain("integer|mochi.track[]|fun(): (integer|mochi.track[])?"), "integer|mochi.track[]")
end

T["plain"]["keeps a function that gives something else"] = function()
	-- `fixed` is read once, so the function form leaves it out.
	local position =
		"\"static\"|\"relative\"|\"absolute\"|\"fixed\"|fun(): (\"static\"|\"relative\"|\"absolute\")?"
	eq(docs.plain(position), position)
	eq(docs.plain("fun(hovered: boolean)"), "fun(hovered: boolean)")
end

T["plain_signature"] = function()
	eq(
		docs.plain_signature("function mochi.code(props: fun():(string)?|string, style?: x)"),
		"function mochi.code(props: string, style?: x)"
	)
	eq(
		-- lua-language-server writes the description of an alias in as comments.
		docs.plain_signature(
			"function f(a: fun():mochi.length|mochi.length\n    -- what a length is\n)"
		),
		"function f(a: mochi.length\n)"
	)
end

local function line_of(file, pattern)
	local lines = vim.split(read("lua/" .. file), "\n", { plain = true })
	for i, line in ipairs(lines) do
		if line:find(pattern, 1, true) then
			return i
		end
	end
	error("no line with " .. pattern)
end

T["field_source"] = new_set()

T["field_source"]["reads the type and description as written"] = function()
	local file = "mochi/window/init.lua"
	local type, optional, desc = docs.field_source(file, line_of(file, "---@field callback?"))
	-- The `?` of the function's return is its own, not the field's.
	eq(type, "fun(self: mochi.window, ev:vim.api.keyset.create_autocmd.callback_args):boolean?")
	eq(optional, true)
	eq(desc, "return true to remove it")
end

T["field_source"]["carries a description on to the lines after it"] = function()
	local file = "mochi/factory/element.lua"
	local _, optional, desc = docs.field_source(file, line_of(file, "---@field snap?"))
	eq(optional, true)
	eq(vim.endswith(desc, "Interactive nodes are always a place to land."), true)
end

T["field_source"]["leaves out a section heading above the next field"] = function()
	-- `-- Flex and grid` is not a doc comment, so `direction` does not take it.
	local file = "mochi/factory/element.lua"
	local _, _, desc = docs.field_source(file, line_of(file, "---@field white_space?"))
	eq(desc, "whether text wraps, inherited")
end

T["comment_above"] = function()
	local file = "mochi/view/components.lua"
	-- A `--` comment above it is for whoever reads the code.
	eq(
		docs.comment_above(file, line_of(file, "---@alias mochi.view.loader_name")),
		"The loaders `m.loader` can draw."
	)
	eq(docs.comment_above(file, 1), "")
end

local function class(name, members, parents)
	return { name = name, file = "lua/x.lua", desc = "", members = members, parents = parents }
end

local function member(name, at, kind)
	return { name = name, kind = kind or "field", type = "integer", desc = "", at = at }
end

T["own_members"] = new_set()

T["own_members"]["says a public parent in one line"] = function()
	local classes = docs.own_members({
		class("mochi.node.props", { member("width", "a:1") }),
		class(
			"mochi.input.props",
			{ member("width", "a:1"), member("value", "b:1") },
			{ "mochi.node.props" }
		),
	})
	eq(
		vim.tbl_map(function(m)
			return m.name
		end, classes[2].members),
		{ "value" }
	)
	eq(classes[2].parents, { "mochi.node.props" })
	eq(
		table
			.concat(docs.class_markdown(classes[2]), "\n")
			:find("Also takes every field of `mochi.node.props`.", 1, true) ~= nil,
		true
	)
end

T["own_members"]["keeps what an internal parent gives"] = function()
	-- `mochi` takes the element constructors from `mochi.factory.element`.
	local classes = docs.own_members({
		class("mochi.factory.element", { member("block", "e:1", "function") }),
		class(
			"mochi",
			{ member("block", "e:1", "function") },
			{ "mochi.factory.element", "tablelib" }
		),
	})
	eq(#classes[2].members, 1)
	eq(classes[2].parents, { "tablelib" })
	-- Lua's own `table` is no field list to point at.
	eq(table.concat(docs.class_markdown(classes[2]), "\n"):find("tablelib", 1, true), nil)
end

T["tidy"] = new_set()

T["tidy"]["shows new as the call that makes it"] = function()
	local new = member("new", "v:1", "method")
	new.type = "mochi.view:new(win: mochi.window, opts?: mochi.view.opts)"
	local classes = docs.tidy({ class("mochi.view", { member("render", "v:2", "method"), new }) })
	eq(classes[1].members[1].kind, "constructor")
	eq(
		classes[1].members[1].type,
		"Mochi.view(win: mochi.window, opts?: mochi.view.opts)\n  -> mochi.view"
	)
end

T["tidy"]["drops See: to a name the reference leaves out"] = function()
	local shown, hidden = member("a", "x:1", "function"), member("b", "x:2", "function")
	shown.desc = "Does a.\nSee: `mochi.view.render`"
	hidden.desc = "Does b.\nSee: `mochi.factory.element.new`"
	docs.tidy({
		class("mochi.view", { member("render", "v:1", "method") }),
		class("mochi.list", { shown, hidden }),
	})
	eq(shown.desc, "Does a.\nSee: `mochi.view.render`")
	eq(hidden.desc, "Does b.")
end

T["tidy"]["drops the values lua-language-server lists after a description"] = function()
	local m = member("align", "x:1", "method")
	m.desc = "Puts it there.\n\n```lua\nwhere:\n    | \"top\"\n    | \"bottom\"\n```"
	docs.tidy({ class("mochi.list", { m }) })
	eq(m.desc, "Puts it there.")
end

T["what the reference leaves out"] = function()
	for _, name in ipairs({ "mochi.config", "mochi.picker.found", "mochi.factory.element" }) do
		eq({ name, docs.topic_of(name).file }, { name, "internals" })
	end
	eq(docs.topic_of("mochi.signal").file, "reactive")
end

--- The functions the reference shows, with whether each has a description:
--- every `function X.name` or `function X:name` of a class the skill
--- documents, or of a parent it takes them from, as `mochi` takes the element
--- constructors, and every `---@field name fun(...)` of such a class. Read from
--- the files git tracks, as the Docs workflow sees them.
local function documented_functions()
	local files = vim.fn.systemlist({ "git", "ls-files", "lua/mochi" })
	local defs, parents = {}, {}
	for _, path in ipairs(files) do
		if path:match("%.lua$") then
			local lines = vim.split(read(path), "\n", { plain = true })
			local class_of = {}
			local class
			for i, line in ipairs(lines) do
				local name, parent = line:match("^%-%-%-@class ([%w_%.]+):?%s*([%w_%.]*)")
				if name then
					class = name
					if parent ~= "" then
						parents[name] = parents[name] or {}
						table.insert(parents[name], parent)
					end
				elseif not line:match("^%-%-%-") then
					local var = line:match("^local ([%w_]+) =")
					if var and class then
						class_of[var] = class
					end
					class = nil
				end
				local field, desc = line:match("^%-%-%-@field%s+([%w_]+%??)%s+fun%b()(.*)$")
				if field and class then
					-- The return type, then the description.
					desc = desc:gsub("^%s*:%s*%b()%??", ""):gsub("^%s*:%s*[%w_%.%[%]|<>]+%??", "")
					table.insert(defs, {
						class = class,
						name = field:gsub("%?$", ""),
						at = path .. ":" .. i,
						described = vim.trim(desc) ~= "",
					})
				end
				local var, fn = line:match("^function ([%w_]+)[%.:]([%w_]+)%(")
				if var and class_of[var] then
					local described, hidden = false, false
					for j = i - 1, 1, -1 do
						local text = lines[j]:match("^%-%-%-%s?(.*)$")
						if not text then
							break
						end
						if text:match("^@package") or text:match("^@private") then
							hidden = true
						elseif text ~= "" and not text:match("^@") then
							described = true
						end
					end
					if not hidden then
						table.insert(defs, {
							class = class_of[var],
							name = fn,
							at = path .. ":" .. i,
							described = described,
						})
					end
				end
			end
		end
	end
	local shown = {}
	local function show(name)
		if not shown[name] then
			shown[name] = true
			for _, parent in ipairs(parents[name] or {}) do
				show(parent)
			end
		end
	end
	for _, def in ipairs(defs) do
		if docs.topic_of(def.class).file ~= "internals" then
			show(def.class)
		end
	end
	return vim.tbl_filter(function(def)
		return shown[def.class]
	end, defs)
end

-- An agent reads only the reference: a function shown with no description
-- leaves it to guess from the name, or read the code.
T["every function the reference shows has a description"] = function()
	local defs = documented_functions()
	local missing = {}
	for _, def in ipairs(defs) do
		if not def.described then
			missing[#missing + 1] = ("%s %s.%s"):format(def.at, def.class, def.name)
		end
	end
	eq(missing, {})
	-- What it looks at: a mistake that finds nothing would pass as well.
	local names = {}
	for _, def in ipairs(defs) do
		names[def.class .. "." .. def.name] = true
	end
	for _, name in ipairs({
		"mochi.factory.element.block",
		"mochi.use_view",
		"mochi.view.render",
		"mochi.window.close",
		"mochi.picker.instance.close",
		"mochi.canvas.context.text",
		"mochi.input.handle.focus",
	}) do
		eq({ name, names[name] }, { name, true })
	end
	eq(names["mochi.view.mount.mount"], nil)
	eq(names["mochi.picker.instance.sync"], nil)
end

-- The text of the skill written by hand: what it names has to be there, as an
-- agent writes code from it.
local HAND_WRITTEN =
	{ "scripts/skill.md", "docs/recipes.md", "docs/design.md", "scripts/skill/example.lua" }

T["every name the skill's own text uses exists"] = function()
	local m = require("mochi")
	local methods = {}
	for _, def in ipairs(documented_functions()) do
		methods[def.class .. ":" .. def.name] = true
	end
	-- Names the skill gives as what not to write.
	local wrong_on_purpose = { vflex = true, text = true, scope = true }
	local tables = { view = Mochi.view, win = Mochi.window, layout = Mochi.layout }
	local classes = { picker = "mochi.picker.instance", ctx = "mochi.canvas.context" }
	-- `m` raises an error for a name it does not have.
	local function get(t, key)
		local ok, value = pcall(function()
			return t[key]
		end)
		return ok and value or nil
	end
	local missing = {}
	for _, path in ipairs(HAND_WRITTEN) do
		local text = read(path)
		local function miss(name)
			missing[#missing + 1] = path .. ": " .. name
		end
		for name, sub in text:gmatch("%f[%w_.]m%.([%a_][%w_]*)%.?([%a_]*)") do
			if not wrong_on_purpose[name] then
				local value = get(m, name)
				if value == nil then
					miss("m." .. name)
				elseif sub ~= "" and type(value) == "table" and get(value, sub) == nil then
					miss("m." .. name .. "." .. sub)
				end
			end
		end
		for name, sub in text:gmatch("%f[%w_]Mochi%.([%a_][%w_]*)%.?([%a_]*)") do
			local value = get(Mochi, name)
			if value == nil then
				miss("Mochi." .. name)
			elseif sub ~= "" and get(value, sub) == nil then
				miss("Mochi." .. name .. "." .. sub)
			end
		end
		for var, name in text:gmatch("%f[%w_]([%a_]+):([%a_][%w_]*)%(") do
			if tables[var] and get(tables[var], name) == nil then
				miss(var .. ":" .. name)
			elseif classes[var] and not methods[classes[var] .. ":" .. name] then
				miss(var .. ":" .. name)
			end
		end
	end
	eq(missing, {})
end

local function backticked(text)
	local names = {}
	for name in text:gmatch("`([^`]+)`") do
		names[#names + 1] = name
	end
	table.sort(names)
	return names
end

T["facts the skill repeats match the code"] = function()
	-- The props read once, as the props of every element say them.
	local props = read("lua/mochi/factory/element.lua")
		:match("Read once, when the element mounts:(.-)\n%-%-%-@class")
		:gsub("\n%-%-%-", " ")
	local skill = read("scripts/skill.md")
	eq(
		backticked(
			skill:match(
				"Some props are read once, when the element mounts, and take no function:(.-)\n\n"
			)
		),
		backticked(props)
	)

	-- The names of the loaders.
	local loaders = {}
	for name in
		skill:match("`m%.loader%(props%)` is a spinner %(`name`:(.-)%)"):gmatch("`\"([%w_]+)\"`")
	do
		loaders[#loaders + 1] = name
	end
	table.sort(loaders)
	local names = require("mochi.view.components").loader_names()
	table.sort(names)
	eq(loaders, names)
end

return T
