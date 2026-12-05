--- A list with methods, for building children from data:
--- `Mochi.list(items):map(function(item, i) return m.block(item) end)`.
--- Every method that returns a list returns a new one, and leaves this one as
--- it was. The functions of Lua's `table` library work on it as methods too:
--- `list:insert(v)`, `list:concat(", ")`, `list:sort()`.
--- `:map` builds the children once. Inside a function child that reruns, every
--- change rebuilds all of them, and rows lose their state. For a list that
--- changes, use `m.each(get_items, render, { key = ... })`, which mounts each key
--- once and only adds, removes or moves the rows that changed.
---@class mochi.list: tablelib
---@overload fun(tbl?: table): mochi.list
local M = {}
M.__index = M
M.__type = "mochi.list"

setmetatable(M, { ---@diagnostic disable-line: param-type-mismatch
	__call = function(_, tbl)
		return M.new(tbl)
	end,
	__index = function(_, k)
		return table[k]
	end,
})

--- Makes `tbl` a list, in place, or an empty list without one.
---@param tbl? table
---@return mochi.list
function M.new(tbl)
	return setmetatable(tbl or {}, M) ---@diagnostic disable-line: param-type-mismatch
end

--- Whether `value` is a list.
---@param value any
---@return boolean
function M.is(value)
	return getmetatable(value) == M
end

--- A new list of what `fn` returns for each item. A `nil` it returns leaves a
--- hole, which renders as nothing.
---@param fn fun(item: any, i: integer): any
---@return mochi.list
function M:map(fn)
	local out = {}
	for i, v in ipairs(self) do
		out[i] = fn(v, i)
	end
	return M.new(out)
end

--- A new list of the items `fn` returns true for, in order.
---@param fn fun(item: any, i: integer): boolean?
---@return mochi.list
function M:filter(fn)
	local out = {}
	for i, v in ipairs(self) do
		if fn(v, i) then
			out[#out + 1] = v
		end
	end
	return M.new(out)
end

--- Whether the list holds `value`.
---@param value any
---@return boolean
function M:contains(value)
	return vim.list_contains(self, value)
end

--- A new list of these items, then the items of each list given. Arguments
--- that are not tables are skipped.
---@param ... table?
---@return mochi.list
function M:extend(...)
	local out = {}
	-- `select` rather than `ipairs`, which would stop at a `nil` argument
	for n = 0, select("#", ...) do
		local tbl = n == 0 and self or select(n, ...)
		if type(tbl) == "table" then
			for _, v in ipairs(tbl) do
				out[#out + 1] = v
			end
		end
	end
	return M.new(out)
end

--- The items from `i` to `j`, as values.
---@param i? integer
---@param j? integer
---@return any ...
function M:unpack(i, j)
	return unpack(self, i, j)
end

--- The first item `fn` returns true for, and its index.
---@param fn fun(item: any, i: integer): boolean?
---@return any? item
---@return integer? i
function M:find(fn)
	for i, v in ipairs(self) do
		if fn(v, i) then
			return v, i
		end
	end
	return nil
end

--- Whether `fn` returns true for every item. True for an empty list.
---@param fn fun(item: any, i: integer): boolean?
---@return boolean
function M:every(fn)
	for i, v in ipairs(self) do
		if not fn(v, i) then
			return false
		end
	end
	return true
end

--- Whether `fn` returns true for any item. False for an empty list.
---@param fn fun(item: any, i: integer): boolean?
---@return boolean
function M:some(fn)
	for i, v in ipairs(self) do
		if fn(v, i) then
			return true
		end
	end
	return false
end

return M
