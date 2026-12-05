local _type = type

---@alias mochi.element.typeof
---| "function"
---| "fragment"
---| "element"

---@class mochi.element
---@field type string basically a tag name or a function/class
---@field typeof mochi.element.typeof more specific type of the element
---@field props mochi.node.props
---@field package key? any
---@field package _owner? any
local M = {}
---@package
M.__index = M
---@package
M.__type = "mochi.element"

---@return mochi.element.typeof
local function typeof_from_type(type)
	if _type(type) == "function" then
		return "function"
	elseif _type(type) == "table" then
		return type.typeof or "fragment"
	elseif _type(type) == "string" then
		if type == "fragment" then
			return "fragment"
		else
			return "element"
		end
	end

	error("Invalid type: " .. tostring(type))
end

--- Builds an element; the constructors in `require("mochi")` call it.
---@package
function M.new(type, props)
	local self = setmetatable({}, M)

	self.type = type
	self.typeof = typeof_from_type(type)
	self.props = props

	if props and props.key then
		self.key = props.key
	end

	return self
end

return M
