--- `local m = require("mochi")`: the elements and what builds them. It also
--- has the functions of `mochi.reactive` that components use: `signal`,
--- `memo`, `effect`, `untrack`, `on_cleanup`, `provide` and `inject`.
---@class mochi: mochi.factory.element
---@field private setup any
local M = {}

--- The global `Mochi`, which `require("mochi")` sets. Each module loads the
--- first time it is read: `Mochi.window(opts)`, `Mochi.view(win)`.
---@class mochi.global
---@field package core mochi.core
---@field animate mochi.animate animations, the clock and easings
---@field log mochi.logger notifications for the user: `Mochi.log(...)`
---@field util mochi.util colors from the colorscheme, highlight groups, throttling
---@field devkit mochi.devkit the inspector and screenshots of a UI
---@field playground mochi.playground a file and a live preview of it, side by side
---@field package factory mochi.factory
---@field window mochi.window floats and splits: `Mochi.window(opts)`
---@field package config mochi.config
---@field package cmd mochi.cmd
---@field layout mochi.layout windows laid out in boxes: `Mochi.layout(opts)`
---@field package object mochi.object
---@field package singleton mochi.singleton
---@field view mochi.view what draws elements into a window: `Mochi.view(win, opts)`
---@field image mochi.image the backend that draws images, and how big they are
---@field picker mochi.picker|fun(opts: mochi.picker.opts): mochi.picker.instance call it to open a picker in windows of its own
---@field reactive mochi.reactive signals, effects, scopes and `flush`
---@field list mochi.list|fun(tbl?: table): mochi.list call it to make a list with methods
---@field views table<mochi.view, true> every view open, as keys: `Mochi.view` adds one, `view:destroy()` takes it away. Weak, so a view nothing else holds can still be collected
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

--- Code, colored by tree-sitter when given a `lang`, as Neovim colors it in a
--- buffer. Lines break at each "\n". Inline, as HTML `code` is: give it
--- `display = "block"` for a block of code. Without a `lang`, or a parser for
--- it, plain text in the `code` style.
---@param props mochi.view.code|string|fun(): string
---@param style? mochi.factory.element.style
---@return mochi.element
function M.code(props, style)
	return require("mochi.view.components").code(props, style)
end

--- An image, drawn over its box in the layout.
---@see mochi.view.mount.image
---@param props mochi.image.props
---@return mochi.element
function M.image(props)
	return require("mochi.view.mount").image(props)
end

--- Cells drawn by `draw`, which runs again whenever a signal it reads changes
--- and lays nothing out: for games, plots and effects.
---@see mochi.view.mount.canvas
---@param props mochi.canvas.props
---@return mochi.element
function M.canvas(props)
	return require("mochi.view.mount").canvas(props)
end

--- A text input, edited with Vim's own keys once it is pressed (`<CR>` or a
--- click). `value` takes a signal that holds what is typed. Use
--- `white_space = "pre-wrap"` for several lines.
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

--- Presets of the `transition`, `starting` and `leaving` props: `collapse`
--- and `slide`.
---@see mochi.motion
M.motion = require("mochi.motion")

--- Renders `content` while `when()` is truthy, and `fallback` otherwise.
---@see mochi.view.mount.show
---@param when fun(): any
---@param content any element, or a function called on each mount
---@param fallback? any
---@return mochi.element
function M.show(when, content, fallback)
	return require("mochi.view.mount").show(when, content, fallback)
end

--- A keyed list: `render` runs once per key, and only the rows whose key comes
--- or goes mount or unmount. Read `item()` and `index()` inside functions to
--- follow replacements and reorders while keeping row-local state.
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
	-- The element functions, such as `m.block` and `m.grid`. A name that is none
	-- of them is a mistake, said at once rather than drawn as a block.
	__index = function(t, k)
		local factory = Mochi.factory.element
		local fn = k ~= "call" and rawget(factory, k)
		if type(fn) ~= "function" then
			error(("mochi has no `m.%s`"):format(tostring(k)), 2)
		end
		t[k] = fn
		return fn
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
