-- mod-version:3.16
local core = require "core"
local command = require "core.command"
local common = require "core.common"
local storage = require "core.storage"
local keymap = require "core.keymap"


-- Copy pasta from pragtical/data/plugins/settings.lua (https://github.com/pragtical/pragtical/blob/1783633f7ef6eaecf0773038e0aae2621cd10c77/data/plugins/settings.lua#L1215)
-- Because I need to save settings after I toggle colors.

local function save_settings()
	local settings = package.loaded["plugins.settings"]
	if not (settings and settings.config) then
		return
	end
	local fp = io.open(USERDIR .. "/user_settings.lua", "w")
	if fp then
		local output = "{\n  [\"config\"] = "
			.. common.serialize(
				settings.config,
				{ pretty = true, escape = true, sort = true, initial_indent = 1 }
			):gsub("^%s+", "")
			.. "\n}\n"
		fp:write("return ", output)
		fp:close()
	end
end


-- State

local MODULE = "theme-switcher"
local KEY = "history"
local history = storage.load(MODULE, KEY)
if type(history) ~= "table" then history = {} end


local function current_theme()
	local settings = package.loaded["plugins.settings"]
	return (settings and settings.config and settings.config.theme) or "default"
end

local function save_history()
	storage.save(MODULE, KEY, history)
end

local function record(name)
	if not name or name == "" then
		return
	end

	if #history == 0 then
		table.insert(history, current_theme())
	end

	for i = #history, 1, -1 do
		if history[i] == name then
			table.remove(history, i)
		end
	end

	table.insert(history, 1, name)

	while #history > 2 do
		table.remove(history)
	end

	save_history()
end

local function apply(name)
	local ok = core.try(core.reload_module, "colors." .. name)
	if not ok then
		core.error("Failed to load theme '%s'", name)
		return
	end
	local settings = package.loaded["plugins.settings"]
	if settings and settings.config then
		settings.config.theme = name
		save_settings()
	end
end

local reload_module = core.reload_module
function core.reload_module(name, ...)
	local theme = type(name) == "string" and name:match("^colors%.(.+)$")
	reload_module(name, ...)
	if theme then
		record(theme)
	end
end

command.add(
	nil,
	{["theme:switch-to-previous"] = function()
		local target = history[2]
		if not target then
			core.log("No previous theme stored yet")
			return
		end
		apply(target)
	end}
)

keymap.add {
	["ctrl+k"] = "theme:switch-to-previous"
}
