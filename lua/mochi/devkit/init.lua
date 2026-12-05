---@class mochi.devkit
local M = {}

--- The inspector. Loaded on first use, because it needs the native core.
---@return mochi.devkit.tree
function M.tree()
	return require("mochi.devkit.tree") --[[@as mochi.devkit.tree]]
end

--- Toggles the inspector for the view in the current window or tab.
function M.inspect()
	local view = Mochi.view.find()
	if view then
		M.tree().toggle(view)
	else
		Mochi.log.warn("No view to inspect")
	end
end

return M
