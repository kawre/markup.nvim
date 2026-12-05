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

T["skill copies match their single source of truth"] = function()
	for _, pair in ipairs({
		{ "docs/design.md", "skills/mochi/design.md" },
		{ "docs/recipes.md", "skills/mochi/recipes.md" },
		{ "scripts/skill/example.lua", "skills/mochi/example.lua" },
	}) do
		eq({ pair[2], read(pair[2]) == read(pair[1]) }, { pair[2], true })
	end
end

return T
