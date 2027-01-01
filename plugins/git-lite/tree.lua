-- Status colors and letters in the file tree.
local common = require "core.common"
local config = require "core.config"
local style = require "core.style"
local model = require "plugins.git-lite.model"

local tree = {}

-- A folder takes the color of its most urgent file.
local RANK = { added = 1, modified = 2, conflict = 3 }

local cache = setmetatable({}, { __mode = "k" })

---Statuses of the files and folders of a repository, by absolute path.
---@param repo plugins.git-lite.repo
function tree.statuses(repo)
  local cached = cache[repo]
  if cached and cached.version == repo.version then return cached.items end
  local items = {}
  local function add(entry, letter, kind)
    if letter == "?" then letter = "U" end
    local path = repo:absolute((entry.path:gsub("/$", "")))
    items[path] = { letter = letter, kind = kind }
    local folder = common.dirname(path)
    while folder and #folder >= #repo.root do
      local current = items[folder]
      if current and RANK[current.kind] >= RANK[kind] then break end
      items[folder] = { kind = kind }
      folder = common.dirname(folder)
    end
  end
  local function kind_of(letter)
    return (letter == "?" or letter == "A") and "added" or "modified"
  end
  -- Work tree changes come last, they describe what the file looks like now.
  for _, entry in ipairs(repo.staged) do add(entry, entry.x, kind_of(entry.x)) end
  for _, entry in ipairs(repo.changes) do add(entry, entry.y, kind_of(entry.y)) end
  for _, entry in ipairs(repo.conflicts) do add(entry, "!", "conflict") end
  cache[repo] = { version = repo.version, items = items }
  return items
end

---@param filename string
---@return {letter?: string, kind: "added"|"modified"|"conflict"}?
function tree.status(filename)
  local repo = model.find(filename)
  -- A repository does not count as containing its own root.
  for _, other in ipairs(model.list) do
    if other.root == filename then repo = other end
  end
  return repo and tree.statuses(repo)[filename]
end

local function color_of(status)
  if status.kind == "conflict" or status.letter == "D" then return style.error end
  return status.kind == "added" and style.good or style.warn
end

---@param treeview plugins.treeview
function tree.setup(treeview)
  local get_item_text = treeview.get_item_text
  function treeview:get_item_text(item, active, hovered)
    local text, font, color = get_item_text(self, item, active, hovered)
    local status = config.plugins["git-lite"].tree_colors
      and tree.status(item.abs_filename)
    if status then color = color_of(status) end
    return text, font, color
  end

  local draw_item_info = treeview.draw_item_info
  function treeview:draw_item_info(item, active, hovered, x, y, w, h)
    local used = draw_item_info(self, item, active, hovered, x, y, w, h)
    local status = config.plugins["git-lite"].tree_colors
      and item.type ~= "dir" and tree.status(item.abs_filename)
    if not status or not status.letter then return used end
    local gap = used > 0 and style.padding.x / 2 or 0
    local width = style.font:get_width(status.letter)
    common.draw_text(
      style.font, color_of(status), status.letter, "center",
      x + w - used - gap - width, y, width, h
    )
    return used + gap + width
  end
end

return tree
