--- Presets of the `transition`, `starting` and `leaving` props, as `m.motion`.
--- Anything they do, an element can do with those props itself.
---@class mochi.motion
local M = {}

--- Like `show`, but the height moves between no rows and `auto`, and hidden
--- content unmounts once it is closed.
---@param when fun(): any
---@param content any element, or a function called on each mount
---@param opts? { duration?: number } ms the height takes to change, 180 by default
---@return mochi.element
function M.collapse(when, content, opts)
	return require("mochi.view.mount").collapse(when, content, opts)
end

---@class mochi.motion.slide.opts
---@field duration? number ms the slide takes, 320 by default
---@field forward? fun(from: any, to: any): boolean whether the new page comes in from the right, which it does by default

--- Shows the page for `key()`, sliding sideways whenever it changes. The page
--- moving away unmounts once it is gone, and the cursor returns to where it was
--- when coming back to a page.
---@generic K
---@param key fun(): K
---@param render fun(key: K): any
---@param opts? mochi.motion.slide.opts
---@return mochi.element
function M.slide(key, render, opts)
	return require("mochi.view.mount").slide(key, render, opts)
end

return M
