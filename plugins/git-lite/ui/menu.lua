-- Right-click menu of the sidebar.
local core = require "core"
local ContextMenu = require "core.contextmenu"
local RootView = require "core.rootview"
local git = require "plugins.git-lite.git"
local model = require "plugins.git-lite.model"
local diff = require "plugins.git-lite.ui.diff"
local actions = require "plugins.git-lite.ui.actions"

local menu = {}

local function confirm(title, message, label, run)
  core.nag_view:show(title, message, {
    { text = label, default_yes = true },
    { text = "Cancel", default_no = true },
  }, function(item) if item.text == label then run() end end)
end

---Run an operation that may stop at conflicts.
local function apply(repo, label, fn)
  repo:operate(label, function()
    local ok, err = fn()
    if not ok then
      local status = git.status(repo.root)
      if status and #status.conflicts > 0 then
        core.warn("Git: resolve the conflicts to finish the %s", label)
        return true
      end
    end
    return ok, err
  end)
end

local function commit_items(repo, commit)
  local short = commit.hash:sub(1, 7)
  local merge = #commit.parents > 1
  local function copy(text, what)
    system.set_clipboard(text)
    core.log("Git: copied %s", what)
  end
  return {
    { text = "Checkout Commit", command = function()
      confirm(
        "Checkout Commit",
        "Check out " .. short .. " without a branch? Commits made there are "
          .. "easy to lose unless you create a branch.",
        "Checkout",
        function()
          repo:operate("checkout", function()
            return git.checkout(repo.root, commit.hash)
          end)
        end
      )
    end },
    { text = "Create Branch Here…", command = function()
      core.command_view:enter("New Branch at " .. short, {
        submit = function(name)
          if name == "" then return end
          repo:operate("create branch", function()
            return git.create_branch(repo.root, name, commit.hash)
          end)
        end,
      })
    end },
    { text = "Create Tag Here…", command = function()
      actions.create_tag(repo, commit.hash)
    end },
    ContextMenu.DIVIDER,
    { text = "Cherry Pick", command = function()
      confirm(
        "Cherry Pick",
        string.format("Apply %s onto %s?", short, repo.branch),
        "Cherry Pick",
        function()
          apply(repo, "cherry-pick", function()
            return git.cherry_pick(repo.root, commit.hash, merge)
          end)
        end
      )
    end },
    { text = "Revert Commit", command = function()
      confirm(
        "Revert Commit",
        string.format("Commit the opposite of %s onto %s?", short, repo.branch),
        "Revert",
        function()
          apply(repo, "revert", function()
            return git.revert(repo.root, commit.hash, merge)
          end)
        end
      )
    end },
    ContextMenu.DIVIDER,
    { text = "Copy Hash", command = function()
      copy(commit.hash, commit.hash)
    end },
    { text = "Copy Subject", command = function()
      copy(commit.subject, "the subject")
    end },
  }
end

local function tag_items(sidebar, repo, tag)
  local name = tag.name
  return {
    { text = "Checkout", command = function()
      confirm(
        "Checkout Tag",
        "Check out " .. name .. " without a branch?",
        "Checkout",
        function()
          repo:operate("checkout", function()
            return git.checkout(repo.root, tag.hash)
          end)
        end
      )
    end },
    { text = "Push", command = function() sidebar:push_tag(name) end },
    { text = "Copy Name", command = function()
      system.set_clipboard(name)
      core.log("Git: copied %s", name)
    end },
    ContextMenu.DIVIDER,
    { text = "Delete", command = function() sidebar:delete_tag(name) end },
    { text = "Delete on Remote", command = function()
      sidebar:push_tag(name, true)
    end },
  }
end

local function remote_items(sidebar, repo, remote)
  local name = remote.name
  local function prompt(label, text, run)
    core.command_view:enter(label, {
      text = text,
      select_text = true,
      submit = function(value)
        if value == "" or value == text then return end
        repo:operate("edit remote", function() return run(value) end)
      end,
    })
  end
  return {
    { text = "Fetch", command = function()
      repo:operate("fetch " .. name, function(job)
        return git.fetch(repo.root, job, name)
      end)
    end },
    { text = "Edit URL…", command = function()
      prompt("URL of " .. name, remote.url, function(url)
        return git.set_remote_url(repo.root, name, url)
      end)
    end },
    { text = "Rename…", command = function()
      prompt("Rename Remote " .. name, name, function(new_name)
        return git.rename_remote(repo.root, name, new_name)
      end)
    end },
    { text = "Copy URL", command = function()
      system.set_clipboard(remote.url)
      core.log("Git: copied the URL of %s", name)
    end },
    ContextMenu.DIVIDER,
    { text = "Remove", command = function() sidebar:remove_remote(name) end },
  }
end

local function entry_items(sidebar, repo, row)
  local entry = row.entry
  local filename = repo:absolute(entry.path)
  local items = {
    { text = "Open Changes", command = function()
      diff.open(repo, entry, row.kind)
    end },
  }
  if system.get_file_info(filename) then
    items[#items + 1] = { text = "Open File", command = function()
      core.open_file(filename)
    end }
  end
  if entry.y ~= "?" or row.kind == "staged" then
    items[#items + 1] = { text = "File History", command = function()
      sidebar:show_history(repo, entry.orig or entry.path)
    end }
  end
  items[#items + 1] = ContextMenu.DIVIDER
  for _, action in ipairs(sidebar:row_actions(row)) do
    items[#items + 1] = {
      text = action.label == "×" and action.hint
        or action.label == "+" and action.hint
        or action.label == "−" and action.hint
        or action.label,
      command = action.action,
    }
  end
  return items
end

---Menu entries for a row of the sidebar.
---@param sidebar plugins.git-lite.sidebar
function menu.items(sidebar, row)
  local repo = model.current
  if not repo or not row then return {} end
  if row.commit then return commit_items(repo, row.commit) end
  if row.remote then return remote_items(sidebar, repo, row.remote) end
  if row.tag then return tag_items(sidebar, repo, row.tag) end
  if row.entry then return entry_items(sidebar, repo, row) end
  if row.stash then
    local items = {}
    for _, action in ipairs(sidebar:row_actions(row)) do
      items[#items + 1] = { text = action.hint, command = action.action }
    end
    return items
  end
  return {}
end

---@param sidebar plugins.git-lite.sidebar
function menu.setup(sidebar)
  local popup = ContextMenu()

  function popup:show(x, y)
    if core.active_view ~= sidebar then return false end
    return self:show_items(menu.items(sidebar, sidebar:row_at(x, y)), x, y)
  end

  local on_view_mouse_pressed = RootView.on_view_mouse_pressed
  function RootView.on_view_mouse_pressed(button, x, y, clicks)
    return popup:on_mouse_pressed(button, x, y, clicks)
      or on_view_mouse_pressed(button, x, y, clicks)
  end
end

return menu
