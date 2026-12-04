---@module 'mini.test'

-- How the skills and the commands of the Claude Code plugin fit together:
-- a skill is named after its folder and starts with the plugin's name, so it is
-- clear in any agent; Claude Code gets `/plugin:verb` from a command that names
-- the skill, and the skill is hidden from its menu.

local new_set = MiniTest.new_set
local eq = MiniTest.expect.equality

local function read(path)
	local file = assert(io.open(path, "rb"))
	local text = file:read("*a")
	file:close()
	return text
end

--- The `key: value` lines of the frontmatter of a Markdown file.
local function frontmatter(path)
	local block = assert(read(path):match("^%-%-%-\n(.-)\n%-%-%-"), path .. " has no frontmatter")
	local out = {}
	for line in (block .. "\n"):gmatch("([^\n]*)\n") do
		local key, value = line:match("^([%w%-]+):%s*(.*)$")
		if key then
			out[key] = value
		end
	end
	return out
end

local plugin = vim.json.decode(read(".claude-plugin/plugin.json")).name

local skills = {}
for _, dir in ipairs(vim.fn.readdir("skills")) do
	skills[dir] = frontmatter("skills/" .. dir .. "/SKILL.md")
end

local commands = {}
for _, file in ipairs(vim.fn.readdir("commands")) do
	local path = "commands/" .. file
	commands[file:gsub("%.md$", "")] = { meta = frontmatter(path), body = read(path) }
end

local T = new_set()

T["a skill is named after its folder and starts with the plugin's name"] = function()
	for dir, meta in pairs(skills) do
		eq(meta.name, dir)
		eq(dir == plugin or vim.startswith(dir, plugin .. "-"), true)
	end
end

T["every command has a description, takes arguments and names a skill that exists"] = function()
	for name, command in pairs(commands) do
		eq(command.meta.description ~= nil, true)
		eq(command.body:find("$ARGUMENTS", 1, true) ~= nil, true)
		local skill = command.body:match("the (%S+) skill")
		eq(skills[skill] ~= nil, true)
	end
end

T["a skill hidden from the menu of Claude Code has a command that names it"] = function()
	for dir, meta in pairs(skills) do
		if meta["user-invocable"] == "false" then
			local named = false
			for _, command in pairs(commands) do
				named = named or command.body:find("the " .. dir .. " skill", 1, true) ~= nil
			end
			eq(named, true)
		end
	end
end

return T
