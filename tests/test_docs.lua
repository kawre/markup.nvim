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

return T
