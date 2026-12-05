---@diagnostic disable: invisible -- part of mochi.nvim, it uses what is internal to it
local lvls = vim.log.levels

--- Notifications for the user: `Mochi.log(...)` at the info level, or
--- `Mochi.log.warn(...)` and so on. Values that are not strings are shown
--- inspected.
---@class mochi.logger
---@field trace fun(...) only with debugging on
---@field debug fun(...) only with debugging on
---@field info fun(...) the same as `Mochi.log(...)`
---@field warn fun(...) a warning
---@field error fun(...) an error
---@field package off fun(...)
local M = {}

local function normalize(msg)
	if type(msg) == "string" then
		return msg
	else
		return vim.inspect(msg)
	end
end

---@private
---@param lvl number
---@param ... any
function M.log(lvl, ...)
	if not Mochi.config.user.logging then
		return
	end
	if not Mochi.config.debug and (lvl == lvls.DEBUG or lvl == lvls.TRACE) then
		return
	end

	local args = vim.tbl_filter(function(v)
		return v ~= nil
	end, { ... })
	local msg = table.concat(vim.tbl_map(normalize, args), " ")

	local function notif()
		vim.notify(msg, lvl, {
			title = Mochi.config.name,
			on_open = function(win)
				local buf = vim.api.nvim_win_get_buf(win)
				vim.api.nvim_set_option_value("filetype", "markdown", { buf = buf })
				vim.api.nvim_set_option_value("spell", false, { win = win })
			end,
		})
	end

	(vim.in_fast_event() and vim.schedule_wrap(notif) or notif)()
end

---@package
function M.inspect(...)
	M.log(lvls.INFO, ...)
end

return setmetatable(M, {
	-- `Mochi.log(...)` is information for the user. The module itself comes
	-- first here, so it must not be taken for the level.
	__call = function(_, ...)
		return M.log(lvls.INFO, ...)
	end,
	__index = function(_, key)
		local lvl = lvls[key:upper()]

		return function(...)
			if lvl then
				return M.log(lvl, ...)
			else
				return M.error("Invalid log level:", key)
			end
		end
	end,
})
