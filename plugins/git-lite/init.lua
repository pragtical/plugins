-- mod-version:3 -- priority:110
local core = require "core"
local common = require "core.common"
local config = require "core.config"
local command = require "core.command"
local keymap = require "core.keymap"
local Doc = require "core.doc"

---@class config.plugins.git-lite
---@field position "explorer"|"right" Share the tree view's pane or dock on the right
---@field visible boolean Show a right-docked sidebar on startup
---@field gutter boolean Mark changed lines in documents
---@field blame boolean Show who last changed the line under the cursor
---@field tree_colors boolean Show file statuses in the file tree
---@field size number Sidebar width
---@field git_path string
---@field refresh_interval number Seconds between status checks
config.plugins["git-lite"] = common.merge({
  position = "explorer",
  visible = true,
  gutter = true,
  blame = true,
  tree_colors = true,
  size = 260 * SCALE,
  git_path = "git",
  refresh_interval = 3,
  config_spec = {
    name = "Git Lite",
    {
      label = "Position",
      description = "Where the sidebar goes. Requires a restart.",
      path = "position",
      type = "selection",
      default = "explorer",
      values = { { "Explorer Pane", "explorer" }, { "Right", "right" } },
    },
    {
      label = "Gutter Markers",
      description = "Mark changed lines in open documents.",
      path = "gutter",
      type = "toggle",
      default = true,
    },
    {
      label = "Line Blame",
      description = "Show who last changed the line under the cursor.",
      path = "blame",
      type = "toggle",
      default = true,
    },
    {
      label = "Tree Colors",
      description = "Show file statuses in the file tree.",
      path = "tree_colors",
      type = "toggle",
      default = true,
    },
    {
      label = "Show Sidebar",
      description = "Show a right-docked sidebar on startup.",
      path = "visible",
      type = "toggle",
      default = true,
    },
    {
      label = "Git Path",
      description = "Git executable to use.",
      path = "git_path",
      type = "file",
      default = "git",
      filters = { "git", "git%.exe$" },
    },
    {
      label = "Refresh Interval",
      description = "Seconds between status checks.",
      path = "refresh_interval",
      type = "number",
      default = 3,
      min = 1,
    },
  },
}, config.plugins["git-lite"])

local model = require "plugins.git-lite.model"
local panel = require "plugins.git-lite.panel"
local editor = require "plugins.git-lite.editor"
local stage = require "plugins.git-lite.stage"
local conflicts = require "plugins.git-lite.conflicts"
local blame = require "plugins.git-lite.blame"
local diffs = require "plugins.git-lite.ui.diff"
local tree = require "plugins.git-lite.tree"
local menu = require "plugins.git-lite.ui.menu"
local actions = require "plugins.git-lite.ui.actions"
local Sidebar = require "plugins.git-lite.ui.sidebar"
local CommitBox = require "plugins.git-lite.ui.commitbox"

local sidebar = Sidebar()
panel.setup(sidebar)
editor.setup()
conflicts.setup()
blame.setup()
menu.setup(sidebar)
if config.plugins.treeview ~= false and package.loaded["plugins.treeview"] then
  tree.setup(package.loaded["plugins.treeview"])
end

core.add_thread(function()
  if package.loaded["plugins.scm"] then
    core.warn(
      "Git: the scm plugin is also enabled, disable it to avoid conflicts"
    )
  end
  while true do
    model.sync()
    if not core.window or system.window_has_focus(core.window) then
      model.refresh()
    end
    coroutine.yield(math.max(1, config.plugins["git-lite"].refresh_interval))
  end
end)

local save = Doc.save
function Doc:save(...)
  local result = save(self, ...)
  if self ~= sidebar.input.doc then model.refresh() end
  return result
end

command.add(nil, {
  ["git:toggle-view"] = panel.toggle,
  ["git:show-explorer"] = panel.hide,

  ["git:focus"] = function()
    if panel.is_shown() and core.active_view == sidebar.input then
      panel.hide()
      panel.focus_editor()
    else
      panel.show()
      sidebar:focus_input()
    end
  end,
})

command.add(function() return model.current ~= nil end, {
  ["git:refresh"] = function()
    model.sync(true)
    model.refresh()
  end,
  ["git:commit"] = function() sidebar:commit() end,
  ["git:stage-all"] = function() sidebar:stage(model.current.changes) end,
  ["git:unstage-all"] = function() sidebar:unstage(model.current.staged) end,
  ["git:select-repository"] = function() sidebar:select_repository() end,
  ["git:show-history"] = function()
    panel.show()
    sidebar:show_history(model.current)
  end,
  ["git:add-remote"] = function() actions.add_remote(model.current) end,
  ["git:create-tag"] = function() actions.create_tag(model.current) end,
  ["git:checkout"] = actions.checkout,
  ["git:fetch"] = actions.fetch,
  ["git:pull"] = actions.pull,
  ["git:push"] = actions.push,
  ["git:sync"] = actions.sync,
  ["git:stash"] = function() sidebar:stash() end,
  ["git:stash-include-untracked"] = function() sidebar:stash(true) end,
})

command.add(function()
  return model.current ~= nil and #model.current.stashes > 0
end, {
  ["git:pop-latest-stash"] = function()
    sidebar:use_stash("pop", model.current.stashes[1])
  end,
})

command.add(function()
  local commit, repo = blame.at_cursor(core.active_view)
  return commit ~= nil and not commit.hash:find("^0+$"), commit, repo
end, {
  ["git:show-line-commit"] = function(commit, repo)
    diffs.open_commit(
      repo,
      { hash = commit.hash, parents = { commit.previous } },
      {
        status = commit.previous and "M" or "A",
        path = commit.path, orig = commit.previous_path,
      }
    )
  end,
})

command.add(nil, {
  ["git:toggle-blame"] = function()
    config.plugins["git-lite"].blame = not config.plugins["git-lite"].blame
    core.redraw = true
  end,
})

command.add(function()
  return model.current ~= nil and model.current.job ~= nil
end, {
  ["git:cancel"] = actions.cancel,
})

command.add(CommitBox, {
  ["git:submit-commit"] = function() sidebar:commit() end,
  ["git:leave-commit-message"] = panel.focus_editor,
})

for _, action in ipairs({ "stage", "unstage", "revert" }) do
  command.add(function()
    local target = stage.target(core.active_view)
    return stage.allows(action, target), target
  end, {
    ["git:" .. action .. "-selection"] = function(target)
      stage.run(action, target)
    end,
  })
end

for _, choice in ipairs({ "current", "incoming", "both" }) do
  command.add(function()
    local block = conflicts.at_cursor(core.active_view)
    return block ~= nil, core.active_view, block
  end, {
    ["git:accept-" .. choice] = function(view, block)
      conflicts.accept(view.doc, block, choice)
    end,
  })
end

command.add(function()
  local view = core.active_view
  local found = view and view.doc and view.doc.abs_filename
    and #conflicts.of(view.doc) > 0
  return found and true or false, view
end, {
  ["git:next-conflict"] = function(view) conflicts.jump(view, 1) end,
  ["git:previous-conflict"] = function(view) conflicts.jump(view, -1) end,
})

for _, action in ipairs({ "continue", "skip", "abort" }) do
  command.add(function()
    local operation = model.current and model.current.operation
    return operation ~= nil and (action ~= "skip" or operation ~= "merge")
  end, {
    ["git:" .. action .. "-operation"] = function()
      sidebar:resolve_operation(action)
    end,
  })
end

local function show_file_history(filename)
  local repo, path = model.find(filename)
  if repo then
    panel.show()
    sidebar:show_history(repo, path)
  end
end

---The file a view is about, if it belongs to a repository.
local function view_file(view)
  local parent = view and view.diff_view_parent
  if parent and parent.git then
    return parent.git.repo:absolute(parent.git.path)
  end
  local filename = view and view.doc and view.doc.abs_filename
  if filename and model.find(filename) then return filename end
end

command.add(function()
  local filename = view_file(core.active_view)
  return filename ~= nil, filename
end, {
  ["git:file-history"] = show_file_history,
})

local treeview = config.plugins.treeview ~= false
  and package.loaded["plugins.treeview"]
if treeview then
  local function tree_file()
    local item = treeview:get_context_item()
    if item and item.type == "file" and model.find(item.abs_filename) then
      return item.abs_filename
    end
  end
  command.add(function()
    local filename = tree_file()
    return filename ~= nil, filename
  end, {
    ["treeview:git-file-history"] = show_file_history,
  })
  treeview.contextmenu:register(function() return tree_file() ~= nil end, {
    { text = "File History", command = "treeview:git-file-history" },
  })
end

if config.plugins.contextmenu ~= false then
  local contextmenu = require "plugins.contextmenu"
  contextmenu:register(function()
    return view_file(core.active_view) ~= nil
  end, {
    contextmenu.DIVIDER,
    { text = "File History", command = "git:file-history" },
  })
  contextmenu:register(function()
    return blame.at_cursor(core.active_view) ~= nil
  end, {
    { text = "Show Commit of This Line", command = "git:show-line-commit" },
  })
  contextmenu:register(function()
    return conflicts.at_cursor(core.active_view) ~= nil
  end, {
    contextmenu.DIVIDER,
    { text = "Accept Current Change", command = "git:accept-current" },
    { text = "Accept Incoming Change", command = "git:accept-incoming" },
    { text = "Accept Both Changes", command = "git:accept-both" },
  })
  contextmenu:register(function()
    local target = stage.target(core.active_view)
    return target ~= nil
  end, {
    contextmenu.DIVIDER,
    { text = "Stage Selected Lines", command = "git:stage-selection" },
    { text = "Unstage Selected Lines", command = "git:unstage-selection" },
    { text = "Revert Selected Lines", command = "git:revert-selection" },
  })
end

keymap.add {
  ["ctrl+alt+s"] = "git:stage-selection",
  ["ctrl+alt+u"] = "git:unstage-selection",
  ["ctrl+alt+z"] = "git:revert-selection",
  ["ctrl+alt+b"] = "git:toggle-blame",
  ["ctrl+shift+g"] = "git:focus",
  ["ctrl+return"] = "git:submit-commit",
  ["escape"] = "git:leave-commit-message",
}

return {
  model = model, sidebar = sidebar, panel = panel, actions = actions,
  stage = stage, conflicts = conflicts,
}
