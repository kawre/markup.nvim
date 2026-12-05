---@diagnostic disable: invisible -- part of mochi.nvim, it uses what is internal to it
local Element = require("mochi.element")

--- Attributes of a highlight group, as `nvim_set_hl` takes them, with the CSS
--- names `color` and `background` for `fg` and `bg`.
---@class mochi.highlight: vim.api.keyset.highlight
---@field color? string|integer as `fg`
---@field background? string|integer as `bg`

---@alias mochi.factory.element.style string|mochi.highlight highlight group, or attributes of one

--- What an element shows: text, a number, an element, a list of them, or a
--- function giving any of those, read again whenever a signal it reads changes.
--- Elements and lists are a plain `table` here, so that completion inside the
--- props of an element offers only props.
---@alias mochi.factory.element.children number|string|table|fun(): any

---@alias mochi.length integer|"auto"|"fit"|"full" cells, or as wide as there is room, the content, or the parent
---@alias mochi.edges integer|integer[] one value for every side, or CSS order: `{ y, x }`, `{ top, x, bottom }`, `{ top, right, bottom, left }`
---@alias mochi.align "start"|"end"|"center"|"stretch"
---@alias mochi.justify "start"|"end"|"center"|"between"|"around"|"evenly"|"stretch"
---@alias mochi.track integer|"auto"|string cells, as wide as the content, or a share such as `"1fr"`
---@alias mochi.border "single"|"rounded"|"double"|"heavy"|"half"|"none"|{ chars: string }
---@alias mochi.overflow "visible"|"hidden"|"clip" `visible` shows what does not fit, `hidden` cuts it off and makes the box a scroll container, `clip` cuts it off along one axis alone

--- Props every element takes. When a prop accepts a value or a function, the
--- function is read again whenever a signal it reads changes.
---@class mochi.node.props
---@field children? mochi.factory.element.children
---@field style? mochi.factory.element.style|fun(): mochi.factory.element.style? highlight group, or attributes of one, or a function giving either
--- Box
---@field display? "block"|"inline"|"flex"|"grid" overrides the tag's layout mode when the element mounts
---@field width? mochi.length|fun(): mochi.length
---@field height? mochi.length|fun(): mochi.length as in CSS, the box keeps it, and what is taller shows below it; `min_height` grows with the content
---@field min_width? mochi.length|fun(): mochi.length
---@field max_width? mochi.length|fun(): mochi.length
---@field min_height? mochi.length|fun(): mochi.length
---@field max_height? mochi.length|fun(): mochi.length
---@field margin? mochi.edges|fun(): mochi.edges vertical margins between blocks collapse, as in CSS: siblings share the larger, and a first or last child's passes through a parent with no padding or border there
---@field margin_top? integer|fun(): integer
---@field margin_right? integer|fun(): integer
---@field margin_bottom? integer|fun(): integer
---@field margin_left? integer|fun(): integer
---@field padding? mochi.edges|fun(): mochi.edges
---@field padding_top? integer|fun(): integer
---@field padding_right? integer|fun(): integer
---@field padding_bottom? integer|fun(): integer
---@field padding_left? integer|fun(): integer
---@field border? mochi.border|false|fun(): (mochi.border|false)? drawn inside the box, around the padding
---@field border_style? mochi.factory.element.style|fun(): mochi.factory.element.style? highlight of the border
---@field border_sides? ("top"|"right"|"bottom"|"left")[]|fun(): ("top"|"right"|"bottom"|"left")[]? the sides to draw, all by default
---@field overflow? mochi.overflow|fun(): mochi.overflow sets `overflow_x` and `overflow_y`, as in CSS
---@field overflow_x? mochi.overflow|fun(): mochi.overflow cuts off what is too wide. As in CSS, `hidden` on either axis cuts off both, whatever the other one says, and makes the box a scroll container: as a flex or grid item, it may shrink below its content. `clip` cuts off only this axis, unless `overflow_y` is `hidden`
---@field overflow_y? mochi.overflow|fun(): mochi.overflow cuts off what is too tall. As in CSS, `hidden` on either axis cuts off both, whatever the other one says, and makes the box a scroll container: as a flex or grid item, it may shrink below its content. `clip` cuts off only this axis, unless `overflow_x` is `hidden`
---@field text_overflow? "clip"|"ellipsis"|string|fun(): "clip"|"ellipsis"|string as CSS `text-overflow`, what single-line text ends in where its width is cut off, by `overflow_x` or by `hidden` on either axis: "clip" (default) or "" cuts it, "ellipsis" ends it in …, and any other string ends it in that string. Needs `white_space = "nowrap"`, or text wraps and nothing is cut. The marker takes the style of this element
---@field white_space? "normal"|"nowrap"|fun(): "normal"|"nowrap" whether text wraps, inherited
--- Flex and grid
---@field direction? "row"|"column"|fun(): "row"|"column"
---@field reverse? boolean|fun(): boolean
---@field wrap? boolean|fun(): boolean
---@field justify? mochi.justify|fun(): mochi.justify? where free space goes along a line, or between grid columns; unset, grid `auto` columns stretch to fill it
---@field align? mochi.align|fun(): mochi.align
---@field align_content? mochi.justify|fun(): mochi.justify? where free space goes between wrapped lines, or between grid rows; unset, they stretch to fill it
---@field align_self? mochi.align|"auto"|fun(): mochi.align|"auto"
---@field justify_items? mochi.align|fun(): mochi.align
---@field justify_self? mochi.align|"auto"|fun(): mochi.align|"auto"
---@field gap? integer|integer[]|fun(): integer|integer[] between children, or `{ rows, columns }`
---@field row_gap? integer|fun(): integer
---@field column_gap? integer|fun(): integer
---@field spacing? integer|fun(): integer the least gap between children
---@field grow? number|fun(): number
---@field shrink? number|fun(): number
---@field basis? mochi.length|fun(): mochi.length
---@field order? integer|fun(): integer
---@field columns? integer|mochi.track[]|fun(): (integer|mochi.track[])? grid columns, or how many equal ones
---@field rows? integer|mochi.track[]|fun(): (integer|mochi.track[])? grid rows, or how many equal ones
---@field auto_flow? "row"|"column"|fun(): "row"|"column"
---@field column? integer|fun(): integer grid column to start in
---@field row? integer|fun(): integer grid row to start in
---@field column_span? integer|fun(): integer
---@field row_span? integer|fun(): integer
--- Position
---@field position? "static"|"relative"|"absolute"|"fixed"|fun(): ("static"|"relative"|"absolute")? `fixed` pins the element above the view, in a float of its own
---@field overlay? boolean with `fixed`, float over the content rather than pushing it down
---@field inset? mochi.edges|fun(): mochi.edges shorthand for `top`, `right`, `bottom` and `left`
---@field top? integer|fun(): integer
---@field right? integer|fun(): integer
---@field bottom? integer|fun(): integer
---@field left? integer|fun(): integer
---@field z? integer|fun(): integer
--- Motion, as CSS transitions
---@field transition? mochi.transition how props move to a new value instead of changing at once: ms for every prop, or by prop, family (`margin`, `padding`, `inset`, `gap`) or `all`, each ms or `{ duration, easing, delay }`. Props in whole cells move: sizes, insets, margins, paddings, gaps. `height = "auto"` and `width = "fit"` move to the size of the content. Anything else changes at once
---@field starting? table|fun(space: mochi.transition.box): table the props it enters from when `show` or `each` mounts it after their first run, as CSS `@starting-style`; a function gets the size of the space it enters
---@field leaving? table|fun(box: mochi.transition.box): table the props it moves to before `show` or `each` unmounts it, which waits for them; a function gets its own size. Coming back while it leaves turns it around
---@field on_transition_end? fun(prop: string) called when a prop that moves gets there
--- Interaction
---@field on_press? fun() called on <CR>, or on a click, which makes the element a place the cursor can land
---@field click? "single"|"double"|false which click of the mouse presses it, single by default
---@field on_hover? fun(hovered: boolean) called as the cursor comes onto the element and leaves it
---@field interactive? boolean|fun(): boolean a place the cursor can land, without `on_press`
---@field inert? boolean|fun(): boolean the element and all in it take no cursor: no snapping onto them, no hover, no press
---@field snap? boolean|fun(): boolean with `false`, a view with `snap = "text"` moves the cursor
--- past the text in here, such as labels and decoration. Inherited, so `true` inside brings it
--- back. Interactive nodes are always a place to land.

---@alias mochi.factory.element.fragment.props
---| { children?: mochi.factory.element.children }
---| mochi.factory.element.children

---@alias mochi.factory.element.props
---| { children?: mochi.factory.element.children }
---| mochi.factory.element.children
---| mochi.node.props

---@alias mochi.factory.element.new
---| fun(props?: mochi.factory.element.props, style?: mochi.factory.element.style|fun(): mochi.factory.element.style?): mochi.element

---@class mochi.factory.element
---@overload fun(type: any, props?: mochi.factory.element.props, style?: mochi.factory.element.style|fun(): mochi.factory.element.style?): mochi.element
local M = Mochi.singleton()

local function resolve(props, style)
	if type(props) ~= "table" or getmetatable(props) then
		-- single child or no props
		props = { children = props }
	else
		if not props.children then
			local new_props = {}
			local positions = {}

			for key, value in pairs(props) do
				if type(key) == "number" then
					positions[#positions + 1] = key
				else
					new_props[key] = value
				end
			end

			-- In the order they were written. `pairs` promises no order, and a
			-- child it put first would be laid out first.
			if #positions > 0 then
				table.sort(positions)
				local children = {}
				for i, position in ipairs(positions) do
					children[i] = props[position]
				end
				new_props.children = children
			end

			props = new_props
		end

		if type(props.children) == "table" and #props.children == 1 then
			-- if children is a table with a single element, unwrap it
			props.children = props.children[1]
		end
	end

	if style then
		-- second style takes priority over props.style
		props.style = style
	end

	return props
end

--- What every constructor builds on; `m.call` is not part of the API.
---@package
---@param type any
---@param props? mochi.factory.element.props
---@param style? mochi.factory.element.style|fun(): mochi.factory.element.style?
function M.call(type, props, style)
	return Element.new(type, resolve(props, style))
end

---@type mochi.factory.element.new
function M.inline(props, style)
	return M.call("inline", props, style)
end

---@type mochi.factory.element.new
function M.block(props, style)
	return M.call("block", props, style)
end

--- An empty row.
function M.newl()
	return M.call("newl", {})
end

---@type mochi.factory.element.new
function M.flex(props, style)
	return M.call("flex", props, style)
end

---@type mochi.factory.element.new
function M.grid(props, style)
	return M.call("grid", props, style)
end

--- A block as wide as its content that the cursor lands on.
---@type mochi.factory.element.new
function M.button(props, style)
	return M.call("button", props, style)
end

---@generic T
---@param fn fun(props?: T): any
---@return fun(props?: T): any
function M.component(fn)
	return function(props)
		return M.call(fn, props)
	end
end

---@param props? mochi.factory.element.fragment.props
function M.fragment(props)
	return M.call("fragment", props)
end

return M
