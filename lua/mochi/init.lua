---@class mochi: mochi.factory.element
---@field private setup any
---@field [string] mochi.factory.element.new
local M = {}

---@class mochi.global
---@field core mochi.core
---@field animate mochi.animate
---@field log mochi.logger
---@field util mochi.util
---@field devkit mochi.devkit
---@field playground mochi.playground
---@field factory mochi.factory
---@field window mochi.window
---@field config mochi.config
---@field cmd mochi.cmd
---@field layout mochi.layout
---@field object mochi.object
---@field singleton mochi.singleton
---@field view mochi.view
---@field image mochi.image
---@field picker mochi.picker|fun(opts: mochi.picker.opts): mochi.picker.instance call it to open a picker in windows of its own
---@field reactive mochi.reactive
---@field list mochi.list|fun(tbl?: table): mochi.list call it to make a list with methods
---@field views table<mochi.view, true> every view open, weakly
_G.Mochi = setmetatable({ views = setmetatable({}, { __mode = "k" }) }, {
	__index = function(t, k)
		t[k] = require("mochi." .. k)
		return rawget(t, k)
	end,
})

local reactive = require("mochi.reactive")
M.signal = reactive.signal
M.memo = reactive.memo
M.effect = reactive.effect
M.untrack = reactive.untrack
M.on_cleanup = reactive.on_cleanup
M.provide = reactive.provide
M.inject = reactive.inject

--- The view a component is rendered in.
---@return mochi.view
function M.use_view()
	local view = reactive.inject(Mochi.view.CONTEXT)
	assert(view, "`use_view` must be called inside a component")
	return view
end

--- Binds a key for as long as the calling component stays mounted.
---@param lhs string
---@param fn function
---@param opts? vim.keymap.set.Opts|{ mode?: string }
function M.use_key(lhs, fn, opts)
	opts = vim.deepcopy(opts or {})
	local mode = opts.mode or "n"
	opts.mode = nil

	local view = M.use_view()
	local win = view.win

	-- Components can overlap, such as pages during a slide, so the latest one wins
	-- and the key goes back to the one before it when that unmounts, or to the
	-- view's own press when it was a press key.
	local id = mode .. " " .. lhs
	local stack = view.key_stacks[id]
	if not stack then
		stack = {}
		view.key_stacks[id] = stack
		win:map(mode, lhs, function()
			stack[#stack].fn()
		end, opts)
	end

	local entry = { fn = fn, opts = opts }
	table.insert(stack, entry)

	reactive.on_cleanup(function()
		for i, other in ipairs(stack) do
			if other == entry then
				table.remove(stack, i)
				break
			end
		end

		if #stack == 0 then
			view.key_stacks[id] = nil
			win:unmap(mode, lhs)
		end
	end)
end

--- A number that animates towards the values written to it.
---@see mochi.animate.value
---@param initial number
---@param defaults? mochi.animate.value_opts
---@return fun(target?: number, opts?: mochi.animate.value_opts): number
function M.animated(initial, defaults)
	return Mochi.animate.value(initial, defaults)
end

--- Cycles through values, such as a loader.
---@see mochi.animate.frames
---@generic T
---@param values T[]
---@param opts? { interval?: number } ms per value, 80 by default
---@return fun(): T
function M.frames(values, opts)
	return Mochi.animate.frames(values, opts)
end

--- A bar with eighths of a cell of precision.
---@see mochi.view.components.progress
---@param props mochi.view.progress
---@return mochi.element
function M.progress(props)
	return require("mochi.view.components").progress(props)
end

--- Code, colored by tree-sitter when given a `lang`.
---@see mochi.view.components.code
function M.code(...)
	return require("mochi.view.components").code(...)
end

--- An image, drawn over its box in the layout.
---@see mochi.view.mount.image
---@param props mochi.image.props
---@return mochi.element
function M.image(props)
	return require("mochi.view.mount").image(props)
end

--- A 2D cell surface drawn directly, independent of the layout engine.
---@see mochi.view.mount.canvas
---@param props mochi.canvas.props
---@return mochi.element
function M.canvas(props)
	return require("mochi.view.mount").canvas(props)
end

--- A text input inside the view. Use `white_space = "pre-wrap"` for wrapping.
---@param props? mochi.input.props
---@param style? mochi.factory.element.style
---@return mochi.element
---@see mochi.view.mount.input
function M.input(props, style)
	return require("mochi.view.mount").input(props, style)
end

--- An animated mark for work in progress, a random one unless named.
---@see mochi.view.components.loader
---@param props? mochi.view.loader
---@return mochi.element
function M.loader(props)
	return require("mochi.view.components").loader(props)
end

--- The old name of `loader`.
---@deprecated use `loader`
M.spinner = M.loader

--- Shows the page for `key()`, sliding sideways whenever it changes.
---@see mochi.view.mount.slide
---@generic K
---@param key fun(): K
---@param render fun(key: K): any
---@param opts? mochi.slide.opts
---@return mochi.element
function M.slide(key, render, opts)
	return require("mochi.view.mount").slide(key, render, opts)
end

--- Like `show`, but the height animates and hidden content unmounts afterwards.
---@see mochi.view.mount.collapse
---@param when fun(): any
---@param content any element, or a function called on each mount
---@param opts? { duration?: number } ms the height takes to change
---@return mochi.element
function M.collapse(when, content, opts)
	return require("mochi.view.mount").collapse(when, content, opts)
end

--- Renders `content` while `when()` is truthy, and `fallback` otherwise.
---@see mochi.view.mount.show
---@param when fun(): any
---@param content any element, or a function called on each mount
---@param fallback? any
---@return mochi.element
function M.show(when, content, fallback)
	return require("mochi.view.mount").show(when, content, fallback)
end

--- Mounts a row per key. Read item() and index() in dynamic children or props
--- to follow replacements and reorders while keeping row-local state.
---@generic T
---@param list fun(): T[]
---@param render fun(item: (fun(): T), index: (fun(): integer)): any
---@param opts? { key?: fun(item: T): any }
---@return mochi.element
function M.each(list, render, opts)
	return require("mochi.view.mount").each(list, render, opts)
end

setmetatable(M, { ---@diagnostic disable-line: param-type-mismatch
	__call = function(_, ...)
		return Mochi.factory.element(...)
	end,
	__index = function(t, k)
		k = k:lower()
		t[k] = function(...)
			if Mochi.factory.element[k] then
				return Mochi.factory.element[k](...)
			else
				return Mochi.factory.element(k, ...)
			end
		end
		return rawget(t, k)
	end,
})

---@private
---@param opts? table
function M.setup(opts)
	Mochi.config.user = Mochi.config.merge(Mochi.config.user, opts or {})
	local animate = Mochi.config.user.animate or {}
	Mochi.animate.vrr = animate.vrr ~= false
	Mochi.animate.set_fps(animate.fps or 60)
	Mochi.cmd.setup()
end

return M
