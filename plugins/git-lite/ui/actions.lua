-- Branch picker and remote operations.
local core = require "core"
local git = require "plugins.git-lite.git"
local model = require "plugins.git-lite.model"

local actions = {}

local function remote_operation(label, fn)
  local repo = model.current
  if not repo then return end
  repo:operate(label, function(job) return fn(repo, job) end, function()
    core.log("Git: %s finished", label)
  end)
end

function actions.fetch()
  remote_operation("Fetch", function(repo, job)
    return git.fetch(repo.root, job)
  end)
end

---Ask how to reconcile a pull that git cannot decide on.
local function ask_pull_mode(on_select)
  core.nag_view:show(
    "Branches Have Diverged",
    "How should the remote changes be combined with yours?",
    {
      { text = "Merge", default_yes = true },
      { text = "Rebase" },
      { text = "Cancel", default_no = true },
    },
    function(item)
      if item.text ~= "Cancel" then on_select(item.text:lower()) end
    end
  )
end

---Pull, then push when `push` is set.
local function pull(label, push, mode)
  local diverged = false
  local repo = model.current
  if not repo then return end
  repo:operate(label, function(job)
    local ok, err = git.pull(repo.root, mode, job)
    if not ok then
      local status = git.status(repo.root)
      if status and #status.conflicts > 0 then
        core.warn("Git: resolve the conflicts to finish the pull")
        return true
      end
      if not mode and err:find("reconcile divergent branches", 1, true) then
        diverged = true
        return true
      end
      return false, err
    end
    if push then
      local status, status_err = git.status(repo.root)
      if not status then return false, status_err end
      return git.push(repo.root, status, job)
    end
    return true
  end, function()
    if diverged then
      ask_pull_mode(function(selected) pull(label, push, selected) end)
    else
      core.log("Git: %s finished", label)
    end
  end)
end

function actions.pull()
  pull("Pull", false)
end

---Ask for the name and address of a new remote.
---@param repo plugins.git-lite.repo
---@param done? fun()
function actions.add_remote(repo, done)
  core.command_view:enter("Remote Name", {
    text = #repo.remotes == 0 and "origin" or "",
    select_text = true,
    submit = function(name)
      if name == "" then return end
      core.command_view:enter("Remote URL of " .. name, {
        submit = function(url)
          if url == "" then return end
          repo:operate("Add remote", function()
            return git.add_remote(repo.root, name, url)
          end, done)
        end,
      })
    end,
  })
end

function actions.push()
  local current = model.current
  if current and current.loaded and #current.remotes == 0 then
    -- There is nowhere to publish to yet.
    return actions.add_remote(current, function()
      current.remotes = git.remotes(current.root)
      actions.push()
    end)
  end
  remote_operation("Push", function(repo, job)
    return git.push(repo.root, repo, job)
  end)
end

---Pull and push, or publish a branch that has no upstream.
function actions.sync()
  local repo = model.current
  if not repo then return end
  if repo.upstream then
    pull("Sync", true)
  else
    actions.push()
  end
end

function actions.cancel()
  local repo = model.current
  if repo and repo.job then repo.job.cancelled = true end
end

---Offer to stash the local changes that keep a branch from being switched to.
local function switch_with_stash(repo, branch)
  core.nag_view:show(
    "Local Changes",
    "Your changes would be overwritten by switching to " .. branch.name .. ".",
    {
      -- Leave them stashed, or apply them again on the other branch.
      { text = "Stash and Switch", default_yes = true },
      { text = "Bring Changes" },
      { text = "Cancel", default_no = true },
    },
    function(item)
      if item.text == "Cancel" then return end
      actions.stash_and_switch(repo, branch, item.text == "Bring Changes")
    end
  )
end

---@param bring boolean Apply the changes after switching
function actions.stash_and_switch(repo, branch, bring)
  repo:operate("Switch branch", function()
    local ok, err = git.stash_push(
      repo.root, "Before switching to " .. branch.name, true
    )
    if not ok then return false, err end
    local stash = git.stashes(repo.root)[1]
    ok, err = git.switch(repo.root, branch)
    if not ok then
      git.stash(repo.root, "pop", stash)
      return false, err
    end
    if bring then
      ok, err = git.stash(repo.root, "pop", stash)
      if not ok then
        core.warn("Git: the changes conflict here, the stash has been kept")
      end
    end
    return true
  end)
end

local function switch(repo, branch)
  local blocked = false
  repo:operate("Switch branch", function()
    local ok, err = git.switch(repo.root, branch)
    if not ok and err:find("would be overwritten", 1, true) then
      blocked = true
      return true
    end
    return ok, err
  end, function()
    if blocked then switch_with_stash(repo, branch) end
  end)
end

---Ask for the name and message of a new tag.
---@param repo plugins.git-lite.repo
---@param hash? string The current commit by default
function actions.create_tag(repo, hash)
  local at = hash and " at " .. hash:sub(1, 7) or ""
  core.command_view:enter("New Tag" .. at, {
    submit = function(name)
      if name == "" then return end
      core.command_view:enter("Message of " .. name .. " (optional)", {
        submit = function(message)
          repo:operate("Create tag", function()
            return git.create_tag(repo.root, name, hash, message)
          end)
        end,
      })
    end,
  })
end

local function pick_branch(repo, branches)
  core.command_view:enter("Switch Branch", {
    typeahead = false,
    submit = function(text, item)
      local choice = item and item.branch
      if not choice then return end
      if choice.create then
        repo:operate("Create branch", function()
          return git.create_branch(repo.root, choice.create)
        end)
      elseif not choice.current then
        switch(repo, choice)
      end
    end,
    suggest = function(text)
      local items, exact = {}, false
      for _, branch in ipairs(branches) do
        if branch.name == text then exact = true end
        if branch.name:lower():find(text:lower(), 1, true) then
          items[#items + 1] = {
            text = branch.name,
            info = (branch.current and "current, " or "") .. branch.date,
            branch = branch,
          }
        end
      end
      if text ~= "" and not exact then
        items[#items + 1] = {
          text = "Create branch " .. text,
          branch = { create = text },
        }
      end
      return items
    end,
  })
end

function actions.checkout()
  local repo = model.current
  if not repo then return end
  core.add_thread(function()
    local branches, err = git.branches(repo.root)
    if not branches then
      core.error("Git: cannot list branches: %s", err)
      return
    end
    pick_branch(repo, branches)
  end)
end

return actions
