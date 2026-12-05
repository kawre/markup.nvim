---@alias mochi.object
---| fun(type?: string): {}

---@type mochi.object
return function(type)
	local M = setmetatable({}, {
		__call = function(t, ...)
			local self = setmetatable({}, t)
			assert(t.new, "Object must have a 'new' method")
			t.new(self, ...)
			return self
		end,
		__type = ("mochi.%s"):format(type or "object"),
	})
	M.__index = M
	return M
end
