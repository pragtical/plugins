-- Commit history and the layout of its graph.
local git = require "plugins.git-lite.git"

local history = {}

---@class plugins.git-lite.graph
---@field lane integer Lane of the commit
---@field incoming boolean A line enters the commit from above
---@field edges integer[][] Lines passing by, from a lane to a lane
---@field parents integer[] Lanes of the parents
---@field below integer[] Lanes continuing under the commit
---@field width integer

---@class plugins.git-lite.commit
---@field hash string
---@field author string
---@field date string
---@field subject string
---@field refs string[]
---@field parents string[]
---@field graph plugins.git-lite.graph

---Lay out lanes for commits in topological order.
---Adapted from the Pragtical SCM plugin.
---@param commits plugins.git-lite.commit[]
function history.layout(commits)
  local lanes = {}
  local function find(hash)
    for i, value in ipairs(lanes) do
      if value == hash then return i end
    end
  end
  for _, commit in ipairs(commits) do
    local lane = find(commit.hash)
    local incoming = lane ~= nil
    if not lane then
      lane = #lanes + 1
      lanes[lane] = commit.hash
    end
    local before = { table.unpack(lanes) }
    table.remove(lanes, lane)
    for i, hash in ipairs(commit.parents) do
      if not find(hash) then
        table.insert(
          lanes, i == 1 and math.min(lane, #lanes + 1) or #lanes + 1, hash
        )
      end
    end
    local graph = {
      lane = lane, incoming = incoming, edges = {}, parents = {}, below = {},
      width = math.max(#before, #lanes, 1),
    }
    for i, hash in ipairs(before) do
      if i ~= lane then graph.edges[#graph.edges + 1] = { i, find(hash) } end
    end
    for _, hash in ipairs(commit.parents) do
      graph.parents[#graph.parents + 1] = find(hash)
    end
    for i = 1, #lanes do graph.below[i] = i end
    commit.graph = graph
  end
end

---Identifies the state of all references, to notice new history.
function history.refs_key(root)
  local _, out = git.run(root, { "show-ref", "--head" })
  return out
end

local FORMAT = "--format=%x01%H%x00%an%x00%at%x00%s%x00%D%x00%P"

local function parse_commit(line)
  local hash, author, time, subject, refs, parents = line:match(
    "^(%x+)%z([^%z]*)%z(%d*)%z([^%z]*)%z([^%z]*)%z([%x ]*)"
  )
  if not hash then return end
  local commit = {
    hash = hash, author = author, subject = subject,
    date = os.date("%Y-%m-%d %H:%M", tonumber(time) or 0),
    refs = {}, parents = {},
  }
  for ref in refs:gmatch("[^,]+") do
    ref = ref:gsub("^%s+", ""):gsub("^HEAD %-> ", "")
    if not ref:match("/HEAD$") then commit.refs[#commit.refs + 1] = ref end
  end
  for parent in parents:gmatch("%x+") do
    commit.parents[#commit.parents + 1] = parent
  end
  return commit
end

---The filtered history of a file leaves gaps, draw it as a single line.
local function layout_line(commits)
  local parents = {}
  for i, commit in ipairs(commits) do
    parents[i] = commit.parents
    commit.parents = { commits[i + 1] and commits[i + 1].hash }
  end
  history.layout(commits)
  for i, commit in ipairs(commits) do commit.parents = parents[i] end
end

---@param limit integer
---@param path? string Only the history of this file, following renames
---@return plugins.git-lite.commit[]?
---@return string? errmsg
function history.load(root, limit, path)
  local args = {
    "log", "--no-color", "--decorate=short", "-n", tostring(limit), FORMAT
  }
  if path then
    table.insert(args, 1, "--literal-pathspecs")
    table.insert(args, 2, "-c")
    table.insert(args, 3, "core.quotepath=false")
    for _, arg in ipairs({ "--follow", "--name-status", "--", path }) do
      args[#args + 1] = arg
    end
  else
    for _, arg in ipairs({
      "--topo-order", "--exclude=refs/stash", "--all", "--"
    }) do
      args[#args + 1] = arg
    end
  end
  local ok, out, err = git.run(root, args)
  if not ok then
    if err:find("does not have any commits", 1, true) then return {} end
    return nil, (err:gsub("%s+$", ""))
  end

  local commits = {}
  for record in out:gmatch("\1([^\1]*)") do
    local line, rest = record:match("^([^\n]*)\n?(.*)$")
    local commit = parse_commit(line)
    if commit then
      if path then
        -- Merges list no files, they keep the name the file had before.
        local previous = commits[#commits] and commits[#commits].file
        local name = previous and (previous.orig or previous.path) or path
        commit.file = { status = "M", path = name }
        local status, names = rest:match("\n?(%u)%d*\t([^\r\n]+)")
        if status then
          local orig, new = names:match("^([^\t]*)\t(.*)$")
          commit.file = { status = status, path = new or names, orig = orig }
        end
      end
      commits[#commits + 1] = commit
    end
  end
  if path then layout_line(commits) else history.layout(commits) end
  return commits
end

---Files changed by a commit, compared with its first parent.
---@param commit plugins.git-lite.commit
---@return {status: string, path: string, orig?: string}[]?
---@return string? errmsg
function history.files(root, commit)
  local args = { "diff-tree", "-r", "-M", "-z", "--name-status" }
  if commit.parents[1] then
    args[#args + 1] = commit.parents[1]
  else
    args[#args + 1] = "--root"
    args[#args + 1] = "--no-commit-id"
  end
  args[#args + 1] = commit.hash
  local ok, out, err = git.run(root, args)
  if not ok then return nil, (err:gsub("%s+$", "")) end
  local records = {}
  for record in out:gmatch("([^%z]*)%z") do records[#records + 1] = record end
  local files, i = {}, 1
  while records[i + 1] do
    local file = { status = records[i]:sub(1, 1), path = records[i + 1] }
    if file.status == "R" or file.status == "C" then
      file.orig, file.path = file.path, records[i + 2]
      i = i + 1
    end
    files[#files + 1] = file
    i = i + 2
  end
  return files
end

return history
