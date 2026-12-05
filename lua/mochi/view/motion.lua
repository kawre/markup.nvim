--- CSS transitions for the props of an element.
---
--- - `transition` animates a prop between the values it is given, as CSS
---   `transition` does: `transition = { height = 200 }`.
--- - `starting` gives an element that `show` or `each` mounts the values it
---   enters from, as CSS `@starting-style`: it is drawn with them once, then
---   moves to its own.
--- - `leaving` gives the values it moves to before `show` or `each` unmounts it,
---   as CSS `transition-behavior: allow-discrete` keeps an element drawn until
---   it is gone.
---
--- Props given in whole cells move between numbers. `height` also moves to and
--- from `auto`, and `width` to and from `fit`, as CSS `interpolate-size` lets
--- them: the target is the size the content takes. Anything else changes at
--- once, as CSS changes a discrete property.

local reactive = require("mochi.reactive")

local M = {}

--- Props given in whole cells, which can move between two numbers.
local CELLS = {
	width = true,
	height = true,
	min_width = true,
	max_width = true,
	min_height = true,
	max_height = true,
	top = true,
	right = true,
	bottom = true,
	left = true,
	row_gap = true,
	column_gap = true,
}
for _, side in ipairs({ "top", "right", "bottom", "left" }) do
	CELLS["margin_" .. side] = true
	CELLS["padding_" .. side] = true
end

--- The name a prop shares with its siblings, so `transition = { padding = 100 }`
--- covers every side, as the shorthand would in CSS.
local FAMILY = {}
for _, side in ipairs({ "top", "right", "bottom", "left" }) do
	FAMILY["margin_" .. side] = "margin"
	FAMILY["padding_" .. side] = "padding"
	FAMILY[side] = "inset"
end
FAMILY.row_gap, FAMILY.column_gap = "gap", "gap"

--- What a prop goes back to when nothing gives it a value, as CSS `initial`.
local INITIAL = {
	width = "auto",
	height = "auto",
	min_width = "auto",
	max_width = "auto",
	min_height = "auto",
	max_height = "auto",
	row_gap = 0,
	column_gap = 0,
	hl = false,
}
for _, side in ipairs({ "top", "right", "bottom", "left" }) do
	INITIAL["margin_" .. side] = 0
	INITIAL["padding_" .. side] = 0
end

--- Keywords that resolve to the size of the content, and the side they size.
local CONTENT_SIZE = {
	height = { auto = "height" },
	min_height = { auto = "height" },
	max_height = { auto = "height" },
	width = { fit = "width" },
	min_width = { fit = "width" },
	max_width = { fit = "width" },
}

---@class mochi.transition.timing
---@field duration? number ms, 200 by default
---@field easing? string|mochi.easing `out_cubic` by default
---@field delay? number ms before it starts

---@alias mochi.transition number|table<string, number|mochi.transition.timing|false> ms for every prop, or the timing of each prop by name, by family (`margin`, `padding`, `inset`, `gap`) or `all`

local DEFAULT_DURATION = 200

--- How a prop moves, or nil when it changes at once.
---@param transition? mochi.transition
---@param name string
---@return mochi.transition.timing?
local function timing(transition, name)
	if transition == nil or not CELLS[name] then
		return nil
	end
	local found
	if type(transition) == "number" then
		found = transition
	else
		found = transition[name]
		if found == nil and FAMILY[name] then
			found = transition[FAMILY[name]]
		end
		if found == nil then
			found = transition.all
		end
	end
	if found == nil or found == false then
		return nil
	end
	if type(found) == "number" then
		return { duration = found }
	end
	return found
end
M.timing = timing

local function describe(view, id)
	local ok, node = pcall(view.engine.describe, view.engine, id)
	if ok and node.x then
		return node
	end
end

--- The size the content of a node takes, as CSS `scrollHeight` and
--- `scrollWidth` measure it: how far its children reach past the start of its
--- content box. A box with a height of its own lays them out all the same.
---@param view mochi.view
---@param id integer
---@param side "width"|"height"
---@return integer?
local function content_size(view, id, side)
	local node = describe(view, id)
	if not node then
		return nil
	end
	local ok, children = pcall(view.engine.children, view.engine, id, 0, 100000, true)
	if not ok then
		return nil
	end
	local start = side == "height" and node.y + node.border[1] + node.padding[1]
		or node.x + node.border[4] + node.padding[4]
	local reach = 0
	for _, child in ipairs(children) do
		if child.x then
			local far = side == "height" and child.y + child.outer_height + child.margin[3]
				or child.x + child.outer_width + child.margin[2]
			reach = math.max(reach, far - start)
		end
	end
	return reach
end
M.content_size = content_size

--- The value a prop has now, in cells, when it holds a keyword.
local function laid_out(view, id, name)
	local side = CONTENT_SIZE[name] and (name:find("height") and "height" or "width")
	if not side then
		return nil
	end
	local node = describe(view, id)
	if not node then
		return nil
	end
	return side == "height" and node.content_height or node.content_width
end

--- The size of a box, and of the space it is laid out in, for `starting` and
--- `leaving` given as functions.
---@class mochi.transition.box
---@field width integer cells
---@field height integer cells

--- The nearest box that is laid out, from `id` up.
local function laid_out_box(view, id)
	while id do
		local node = describe(view, id)
		if node then
			return node
		end
		local ok, info = pcall(view.engine.describe, view.engine, id)
		id = ok and info.parent or nil
	end
end

---@class mochi.view.motion.prop
---@field target any the value bound to it
---@field bound? boolean whether anything bound it
---@field shown any the value sent to the engine
---@field value? function the animated number, made for a move and gone after it
---@field scope? table what owns `value` and the effect that sends it
---@field moving? boolean whether `value` drives what is sent
---@field pending? any a keyword waiting for the content to be measured
---@field ends function[] called when it gets where it is going

---@class mochi.view.motion
---@field view mochi.view
---@field id integer
---@field parent integer
---@field props table
---@field set fun(name: string, value: any)
---@field props_now table<string, mochi.view.motion.prop>
---@field owner? table
---@field leaving_now? table<string, any>
---@field gone boolean whether its element unmounted
local Motion = {}
Motion.__index = Motion

--- A controller for one element, which every style prop of it goes through.
---@param view mochi.view
---@param id integer
---@param parent integer where it is mounted, to size `starting` against
---@param props table
---@param set fun(name: string, value: any) sends one prop as it is
---@param appear boolean whether `starting` applies
---@param expand fun(values: table): table spells out shorthands such as `padding`
---@return mochi.view.motion
function M.new(view, id, parent, props, set, appear, expand)
	local self = setmetatable({
		view = view,
		id = id,
		parent = parent,
		props = props,
		set = function(name, value)
			if value == nil then
				value = INITIAL[name]
			end
			set(name, value)
		end,
		gone = false,
		props_now = {},
		owner = reactive.current_owner(),
		expand = expand,
	}, Motion)
	-- Its node goes with its owner: what waits for a commit must then not
	-- write to it.
	reactive.on_cleanup(function()
		self.gone = true
	end)
	if appear and props.starting then
		local starting = props.starting
		if type(starting) == "function" then
			local space = laid_out_box(view, parent)
			starting = starting({
				width = space and space.content_width or view:columns(),
				height = space and space.content_height or 0,
			})
		end
		self.starting = expand(starting)
		view:after_commit(function()
			if not self.gone then
				self:enter()
			end
		end)
	end
	return self
end

function Motion:state(name)
	local state = self.props_now[name]
	if not state then
		state = { ends = {} }
		self.props_now[name] = state
	end
	return state
end

--- Sends `value` for `name` at once.
function Motion:jump(name, value)
	local state = self:state(name)
	if state.moving then
		self:settle(name)
	end
	state.shown = value
	self.set(name, value)
end

--- Drops the animated number of `name`, stopping it where it is. A prop at
--- rest keeps no effect, as a fresh render of it would not.
function Motion:settle(name)
	local state = self:state(name)
	state.moving = false
	if state.scope then
		reactive.dispose(state.scope)
		state.scope, state.value = nil, nil
	end
end

--- Calls what waits for `name` to get where it was going.
function Motion:arrive(name)
	local state = self:state(name)
	local ends = state.ends
	state.ends = {}
	for _, fn in ipairs(ends) do
		fn()
	end
	local on_end = self.props.on_transition_end
	if on_end then
		on_end(name)
	end
end

--- Moves `name` from the number it shows to `to`, or jumps there when the
--- prop has no transition. `final` is what it holds once there, such as `auto`
--- after moving to the height `auto` resolved to.
function Motion:move(name, to, final)
	local state = self:state(name)
	local settings = timing(self.props.transition, name)
	local from = state.moving and state.value() or state.shown
	if from == nil then
		from = INITIAL[name]
	end
	if type(from) ~= "number" then
		from = laid_out(self.view, self.id, name)
	end
	if not settings or type(from) ~= "number" or type(to) ~= "number" then
		self:jump(name, final == nil and to or final)
		-- Only what was to move gets somewhere: a discrete prop just changes.
		if settings then
			self:arrive(name)
		end
		return
	end

	if not state.value then
		-- Made in the element's owner, so it stops when the element goes.
		local _, created = reactive.scope(function()
			state.value = Mochi.animate.value(from, { step = 1 })
			reactive.effect(function()
				local value = state.value()
				if state.moving then
					state.shown = math.floor(value + 0.5)
					self.set(name, state.shown)
				end
			end)
		end, self.owner)
		state.scope = created
	end

	state.moving = false
	state.value(from, { duration = 0 })
	state.moving = true
	state.value(to, {
		duration = settings.duration or DEFAULT_DURATION,
		easing = settings.easing,
		delay = settings.delay,
		done = function()
			self:settle(name)
			state.shown = final == nil and to or final
			self.set(name, state.shown)
			self:arrive(name)
		end,
	})
end

--- Moves `name` to `value`. `fresh` says the layout is that of the last
--- commit, as it is right after one, so a keyword is measured at once.
---@param fresh? boolean
function Motion:go(name, value, fresh)
	local state = self:state(name)
	local keyword = CONTENT_SIZE[name] and CONTENT_SIZE[name][value]

	if keyword and fresh and timing(self.props.transition, name) then
		state.pending = nil
		self:move(name, content_size(self.view, self.id, keyword), value)
		return
	end

	if keyword and timing(self.props.transition, name) then
		-- Where the content ends is known once it is laid out: hold the number
		-- shown until then, so a box that is `auto` now does not jump.
		-- A box moving now keeps moving until then.
		if not state.moving and type(state.shown) ~= "number" then
			local from = laid_out(self.view, self.id, name)
			if from then
				self:jump(name, from)
			end
		end
		state.pending = value
		self.view:after_commit(function()
			if self.gone or state.pending ~= value then
				return
			end
			state.pending = nil
			local size = content_size(self.view, self.id, keyword)
			self:move(name, size, value)
		end)
		return
	end

	state.pending = nil
	self:move(name, value)
end

--- A value bound to `name` changed to `value`.
function Motion:bind(name, value)
	local state = self:state(name)
	local first = state.target == nil and not state.bound
	state.bound = true
	state.target = value

	if first then
		local starting = self.starting and self.starting[name]
		state.shown = starting ~= nil and starting or value
		self.set(name, state.shown)
		return
	end
	if self.starting or (self.leaving_now and self.leaving_now[name] ~= nil) then
		-- Entering or leaving: it moves there once that is over.
		return
	end
	self:go(name, value)
end

--- Draws the props only `starting` gives a value, once the others are bound.
function Motion:begin()
	for name, value in pairs(self.starting or {}) do
		local state = self:state(name)
		if not state.bound then
			state.shown = value
			self.set(name, value)
		end
	end
end

--- The value a prop goes back to: the one bound to it, or CSS `initial`.
function Motion:own(name)
	local state = self:state(name)
	if state.bound then
		return state.target
	end
	return INITIAL[name]
end

--- Moves every prop `starting` gave a value to its own.
function Motion:enter()
	local starting = self.starting
	if not starting then
		return
	end
	self.starting = nil
	for name in pairs(starting) do
		if not (self.leaving_now and self.leaving_now[name] ~= nil) then
			self:go(name, self:own(name), true)
		end
	end
end

--- Moves to the values of `leaving`, calling `done` once every prop that moves
--- got there, or at once when none does.
---@param done fun()
function Motion:leave(done)
	local leaving = self.props.leaving
	if type(leaving) == "function" then
		local node = describe(self.view, self.id)
		leaving = leaving({
			width = node and node.outer_width or 0,
			height = node and node.outer_height or 0,
		})
	end
	leaving = self.expand(leaving or {})
	self.leaving_now = leaving
	self.starting = nil

	local waiting = 0
	local finished = false
	local function arrived()
		waiting = waiting - 1
		if waiting == 0 and not finished and self.leaving_now == leaving then
			finished = true
			done()
		end
	end

	-- Discrete props first, as CSS applies them as the exit starts.
	local moving = {}
	for name, value in pairs(leaving) do
		if timing(self.props.transition, name) then
			moving[#moving + 1] = { name, value }
		else
			self:jump(name, value)
		end
	end
	for _, entry in ipairs(moving) do
		waiting = waiting + 1
		table.insert(self:state(entry[1]).ends, arrived)
	end
	if waiting == 0 then
		finished = true
		done()
		return
	end
	for _, entry in ipairs(moving) do
		self:go(entry[1], entry[2])
	end
end

--- Comes back from leaving: every prop moves back to the value bound to it.
function Motion:stay()
	local leaving = self.leaving_now
	if not leaving then
		return
	end
	self.leaving_now = nil
	for name in pairs(leaving) do
		self:state(name).ends = {}
		if timing(self.props.transition, name) then
			self:go(name, self:own(name))
		else
			self:jump(name, self:own(name))
		end
	end
end

--- Whether an element needs a controller.
function M.wanted(props)
	return props.transition ~= nil or props.starting ~= nil or props.leaving ~= nil
end

return M
