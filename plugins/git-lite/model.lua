-- Repository state shared by every part of the plugin.
local core = require "core"
local common = require "core.common"
local git = require "plugins.git-lite.git"
local history = require "plugins.git-lite.history"

local model = {
  ---@type table<string, plugins.git-lite.repo>
  repos = {},
  ---@type plugins.git-lite.repo[] Repositories of the open projects
  list = {},
  ---@type plugins.git-lite.repo?
  current = nil,
}

-- Project directory to repository root, to avoid running git on every sync.
local roots = {}
local syncing = false

---@class plugins.git-lite.repo : plugins.git-lite.status
---@field root string
---@field git_dir string
---@field name string
---@field loaded boolean
---@field busy boolean An operation that modifies the repository is running
---@field activity? string Label of the running operation
---@field job? {cancelled?: boolean}
---@field merging boolean
---@field stashes plugins.git-lite.stash[]
---@field remotes plugins.git-lite.remote[]
---@field tags plugins.git-lite.tag[]
---@field history_path? string File the history is limited to
---@field operation? "rebase"|"cherry-pick"|"revert"|"merge"
---@field error? string
---@field version integer Incremented when the state changes
---@field history? plugins.git-lite.commit[] Loaded once it is wanted
---@field history_limit integer
---@field history_wanted? boolean
---@field history_version integer
local Repo = {}
Repo.__index = Repo

local function new_repo(root, git_dir)
  return setmetatable({
    root = root, git_dir = git_dir, name = common.basename(root),
    branch = "", ahead = 0, behind = 0, unborn = false,
    staged = {}, changes = {}, conflicts = {}, stashes = {}, remotes = {}, tags = {},
    loaded = false, busy = false, merging = false, version = 0,
    history_limit = 100, history_version = 0,
  }, Repo)
end

---@param path string Path relative to the repository root
function Repo:absolute(path)
  return self.root .. PATHSEP .. (path:gsub("/", PATHSEP))
end

---Reload the status. Requests made while one is running are merged.
function Repo:refresh()
  if self.refreshing then
    self.stale = true
    return
  end
  self.refreshing = true
  core.add_thread(function()
    repeat
      self.stale = false
      local status, err = git.status(self.root)
      local operation = git.operation(self.git_dir)
      local stashes = git.stashes(self.root)
      local remotes = git.remotes(self.root)
      local tags = git.tags(self.root)
      -- A result that predates a newer request is dropped.
      if not self.stale then
        self:apply(status, err, operation, stashes, remotes, tags)
      end
      if self.history_wanted then self:update_history() end
    until not self.stale
    self.refreshing = false
  end)
end

local function signature(status, err, operation, git_dir)
  -- The index can change without the status letters changing.
  local index = system.get_file_info(git_dir .. PATHSEP .. "index")
  local parts = {
    tostring(err), tostring(operation),
    index and (index.modified .. ":" .. index.size) or ""
  }
  if status then
    for _, key in ipairs({ "branch", "upstream", "ahead", "behind" }) do
      parts[#parts + 1] = tostring(status[key])
    end
    for _, key in ipairs({ "staged", "changes", "conflicts" }) do
      parts[#parts + 1] = key
      for _, entry in ipairs(status[key]) do
        parts[#parts + 1] = entry.x .. entry.y .. entry.path
      end
    end
  end
  return table.concat(parts, "\0")
end

function Repo:apply(status, err, operation, stashes, remotes, tags)
  local key = signature(status, err, operation, self.git_dir)
  for _, stash in ipairs(stashes) do key = key .. "\0" .. stash.hash end
  for _, remote in ipairs(remotes) do
    key = key .. "\0" .. remote.name .. "\0" .. remote.url
  end
  for _, tag in ipairs(tags) do
    key = key .. "\0" .. tag.name .. "\0" .. tag.hash
  end
  if self.loaded and key == self.signature then return end
  self.signature, self.loaded = key, true
  self.error, self.operation = err, operation
  self.merging = operation == "merge"
  self.stashes, self.remotes, self.tags = stashes, remotes, tags
  if status then
    for name, value in pairs(status) do self[name] = value end
    self.upstream = status.upstream
  else
    self.staged, self.changes, self.conflicts = {}, {}, {}
  end
  self.version = self.version + 1
  core.redraw = true
end

---Read the log again if the references or the limit changed.
function Repo:update_history()
  local path = self.history_path
  local key = self.history_limit .. "\0" .. tostring(path) .. "\0"
    .. history.refs_key(self.root)
  if key == self.history_key then return end
  local commits, err = history.load(self.root, self.history_limit, path)
  -- Another file may have been asked for in the meantime.
  if path ~= self.history_path then
    self.stale = true
    return
  end
  if not commits then core.warn("Git: cannot read history: %s", err) end
  self.history, self.history_key = commits or {}, key
  self.history_version = self.history_version + 1
  core.redraw = true
end

---Run a modifying operation, one at a time, and refresh afterwards.
---@param label string
---@param fn fun(job: table): boolean, string?
---@param done? fun()
---@return boolean started
function Repo:operate(label, fn, done)
  if self.busy then
    core.warn("Git: another operation is still running")
    return false
  end
  local job = {}
  self.busy, self.activity, self.job = true, label, job
  core.redraw = true
  core.add_thread(function()
    local ran, ok = core.try(function()
      local success, message = fn(job)
      if job.cancelled then
        core.log("Git: %s cancelled", label)
      elseif not success then
        core.error("Git: %s failed: %s", label, message or "unknown error")
      end
      return success
    end)
    self.busy, self.activity, self.job = false, nil, nil
    self:refresh()
    core.redraw = true
    if ran and ok and done then done() end
  end)
  return true
end

---Match the repository list to the open projects.
---@param force? boolean Look again for repositories in every project
function model.sync(force)
  if syncing then return end
  syncing = true
  if force then roots = {} end
  core.add_thread(function()
    local list, seen = {}, {}
    for _, project in ipairs(core.projects) do
      local path = project.path
      local found = roots[path]
      if not found or not system.get_file_info(found.git_dir) then
        found = nil
        -- Projects outside a repository are only queried once `.git` appears.
        if roots[path] == nil or system.get_file_info(path .. PATHSEP .. ".git") then
          local root, git_dir = git.discover(path)
          found = root and { root = root, git_dir = git_dir }
        end
        roots[path] = found or false
      end
      if found and not seen[found.root] then
        seen[found.root] = true
        model.repos[found.root] = model.repos[found.root]
          or new_repo(found.root, found.git_dir)
        list[#list + 1] = model.repos[found.root]
      end
    end
    model.list = list
    if not model.current or not seen[model.current.root] then
      model.current = list[1]
      if model.current then model.current:refresh() end
      core.redraw = true
    end
    syncing = false
  end)
end

---Refresh every open repository.
function model.refresh()
  for _, repo in ipairs(model.list) do repo:refresh() end
end

---Find the innermost repository containing a file.
---@param filename string
---@return plugins.git-lite.repo?
---@return string? path Path relative to the repository root
function model.find(filename)
  local found
  for _, repo in ipairs(model.list) do
    if common.path_belongs_to(filename, repo.root)
      and (not found or #repo.root > #found.root)
    then
      found = repo
    end
  end
  if found then
    return found, (filename:sub(#found.root + 2):gsub("\\", "/"))
  end
end

return model
