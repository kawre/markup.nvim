---@class markup: markup.factory.element
---@field private setup any
---@field [string] markup.factory.element.new
local M = {}

---@class markup.global
---@field core markup.core
---@field animate markup.animate
---@field log markup.logger
---@field util markup.util
---@field devkit markup.devkit
---@field playground markup.playground
---@field factory markup.factory
---@field window markup.window
---@field config markup.config
---@field cmd markup.cmd
---@field layout markup.layout
---@field object markup.object
---@field singleton markup.singleton
---@field view markup.view
---@field image markup.image
---@field picker markup.picker|fun(opts: markup.picker.opts): markup.picker.instance call it to open a picker in windows of its own
---@field reactive markup.reactive
---@field list markup.list
---@field views table<markup.view, true> every view open, weakly
_G.Markup = setmetatable({ views = setmetatable({}, { __mode = "k" }) }, {
	__index = function(t, k)
		t[k] = require("markup." .. k)
		return rawget(t, k)
	end,
})

local reactive = require("markup.reactive")
M.signal = reactive.signal
M.memo = reactive.memo
M.effect = reactive.effect
M.untrack = reactive.untrack
M.on_cleanup = reactive.on_cleanup
M.provide = reactive.provide
M.inject = reactive.inject

--- The view a component is rendered in.
---@return markup.view
function M.use_view()
	local view = reactive.inject(Markup.view.CONTEXT)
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
---@see markup.animate.value
---@param initial number
---@param defaults? markup.animate.value_opts
---@return fun(target?: number, opts?: markup.animate.value_opts): number
function M.animated(initial, defaults)
	return Markup.animate.value(initial, defaults)
end

--- Cycles through values, such as a loader.
---@see markup.animate.frames
---@generic T
---@param values T[]
---@param opts? { interval?: number } ms per value, 80 by default
---@return fun(): T
function M.frames(values, opts)
	return Markup.animate.frames(values, opts)
end

--- A bar with eighths of a cell of precision.
---@see markup.view.components.progress
---@param props markup.view.progress
---@return markup.element
function M.progress(props)
	return require("markup.view.components").progress(props)
end

--- Code, colored by tree-sitter when given a `lang`.
---@see markup.view.components.code
function M.code(...)
	return require("markup.view.components").code(...)
end

--- Code, colored by tree-sitter when given a `lang`.
---@see markup.view.components.code
function M.code(...)
	return require("markup.view.components").code(...)
end

--- An image, drawn over its box in the layout.
---@see markup.view.mount.image
---@param props markup.image.props
---@return markup.element
function M.image(props)
	return require("markup.view.mount").image(props)
end

--- A 2D cell surface drawn directly, independent of the layout engine.
---@see markup.view.mount.canvas
---@param props markup.canvas.props
---@return markup.element
function M.canvas(props)
	return require("markup.view.mount").canvas(props)
end

--- A text input inside the view. Use `white_space = "pre-wrap"` for wrapping.
---@param props? markup.input.props
---@param style? markup.factory.element.style
---@return markup.element
---@see markup.view.mount.input
function M.input(props, style)
	return require("markup.view.mount").input(props, style)
end

--- An animated mark for work in progress, a random one unless named.
---@see markup.view.components.loader
---@param props? markup.view.loader
---@return markup.element
function M.loader(props)
	return require("markup.view.components").loader(props)
end

--- The old name of `loader`.
---@deprecated use `loader`
M.spinner = M.loader

--- Shows the page for `key()`, sliding sideways whenever it changes.
---@see markup.view.mount.slide
---@generic K
---@param key fun(): K
---@param render fun(key: K): any
---@param opts? markup.slide.opts
---@return markup.element
function M.slide(key, render, opts)
	return require("markup.view.mount").slide(key, render, opts)
end

--- Like `show`, but the height animates and hidden content unmounts afterwards.
---@see markup.view.mount.collapse
---@param when fun(): any
---@param content any element, or a function called on each mount
---@param opts? { duration?: number } ms the height takes to change
---@return markup.element
function M.collapse(when, content, opts)
	return require("markup.view.mount").collapse(when, content, opts)
end

--- Renders `content` while `when()` is truthy, and `fallback` otherwise.
---@see markup.view.mount.show
---@param when fun(): any
---@param content any element, or a function called on each mount
---@param fallback? any
---@return markup.element
function M.show(when, content, fallback)
	return require("markup.view.mount").show(when, content, fallback)
end

--- Mounts a row per key. Read item() and index() in dynamic children or props
--- to follow replacements and reorders while keeping row-local state.
---@generic T
---@param list fun(): T[]
---@param render fun(item: (fun(): T), index: (fun(): integer)): any
---@param opts? { key?: fun(item: T): any }
---@return markup.element
function M.each(list, render, opts)
	return require("markup.view.mount").each(list, render, opts)
end

setmetatable(M, { ---@diagnostic disable-line: param-type-mismatch
	__call = function(_, ...)
		return Markup.factory.element(...)
	end,
	__index = function(t, k)
		k = k:lower()
		t[k] = function(...)
			if Markup.factory.element[k] then
				return Markup.factory.element[k](...)
			else
				return Markup.factory.element(k, ...)
			end
		end
		return rawget(t, k)
	end,
})

_G.Markup.list = require("markup.collection.list")

---@private
---@param opts? table
function M.setup(opts)
	Markup.config.user = Markup.config.merge(Markup.config.user, opts or {})
	local animate = Markup.config.user.animate or {}
	Markup.animate.vrr = animate.vrr ~= false
	Markup.animate.set_fps(animate.fps or 60)
	Markup.cmd.setup()
end

return M
