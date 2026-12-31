-- Who last changed the line under the cursor.
local core = require "core"
local config = require "core.config"
local style = require "core.style"
local DocView = require "core.docview"
local git = require "plugins.git-lite.git"
local model = require "plugins.git-lite.model"

local blame = {}

local SIZE_LIMIT = 2 * 1024 * 1024
local IDLE = 0.5
local NOT_COMMITTED = "^0+$"

---@class plugins.git-lite.blame.commit
---@field hash string
---@field author string
---@field time integer
---@field subject string
---@field path string Path of the file in the commit
---@field previous? string Commit holding the version before
---@field previous_path? string

---Parse `git blame --porcelain`.
---@return plugins.git-lite.blame.commit[] lines Indexed by line number
function blame.parse(output)
  local lines, commits, commit, number = {}, {}, nil, nil
  for text in output:gmatch("([^\n]*)\n") do
    local hash, final = text:match("^(%x+) %d+ (%d+)")
    if hash then
      commits[hash] = commits[hash] or { hash = hash }
      commit, number = commits[hash], tonumber(final)
    elseif commit and text:sub(1, 1) == "\t" then
      lines[number] = commit
    elseif commit then
      local key, value = text:match("^(%S+) (.*)$")
      if key == "author" then
        commit.author = value
      elseif key == "author-time" then
        commit.time = tonumber(value)
      elseif key == "summary" then
        commit.subject = value
      elseif key == "filename" then
        commit.path = value
      elseif key == "previous" then
        commit.previous, commit.previous_path = value:match("^(%x+) (.*)$")
      end
    end
  end
  return lines
end

---@param time integer
---@param now? integer
function blame.age(time, now)
  local seconds = math.max(0, (now or os.time()) - time)
  for _, unit in ipairs({
    { 31536000, "year" }, { 2592000, "month" }, { 86400, "day" },
    { 3600, "hour" }, { 60, "minute" },
  }) do
    local count = math.floor(seconds / unit[1])
    if count > 0 then
      return count .. " " .. unit[2] .. (count > 1 and "s" or "") .. " ago"
    end
  end
  return "just now"
end

---Blame the text of a document, including its unsaved edits.
---@param root string
---@param path string
---@param doc core.doc
---@return plugins.git-lite.blame.commit[]?
function blame.load(root, path, doc)
  local indexed = git.read_blob(root, "", path)
  if not indexed then return end
  local text = table.concat(doc.lines)
  if #text > SIZE_LIMIT then return end
  if indexed:find("\r\n", 1, true) then text = text:gsub("\n", "\r\n") end
  if doc.bom then text = doc.bom .. text end
  local ok, out = git.run(
    root, { "blame", "--porcelain", "--contents", "-", "--", path }, text
  )
  if ok then return blame.parse(out) end
end

local function applies(view)
  return config.plugins["git-lite"].blame
    and view and view.extends and view:extends(DocView)
    and view.doc.abs_filename and not view.diff_view_parent
end

---Current blame of a document, nil while it is being read again.
local function current(doc)
  local cache = doc.git_blame
  if cache and cache.lines == doc.lines and cache.edits == doc.git_edits then
    return cache.commits
  end
end

---The commit of the line under the cursor.
---@return plugins.git-lite.blame.commit?
---@return plugins.git-lite.repo?
function blame.at_cursor(view)
  if not applies(view) then return end
  local commits = current(view.doc)
  local commit = commits and commits[view.doc:get_selection()]
  if commit then return commit, (model.find(view.doc.abs_filename)) end
end

local changed_at = setmetatable({}, { __mode = "k" })

---Read the blame of the focused document once it stops changing.
local function update()
  local view = core.active_view
  if not applies(view) then return end
  local doc = view.doc
  local repo, path = model.find(doc.abs_filename)
  if not repo or not repo.loaded then return end

  local cache = doc.git_blame
  local edited = not cache or cache.lines ~= doc.lines
    or cache.edits ~= doc.git_edits
  if not edited and cache.version == repo.version then return end

  local seen = changed_at[doc]
  if not seen or seen.edits ~= doc.git_edits then
    seen = { edits = doc.git_edits, at = system.get_time() }
    changed_at[doc] = seen
  end
  if system.get_time() - seen.at < IDLE then return end

  local lines, edits, version = doc.lines, doc.git_edits, repo.version
  local commits = blame.load(repo.root, path, doc)
  doc.git_blame = {
    lines = lines, edits = edits, version = version, commits = commits or {},
  }
  core.redraw = true
end

function blame.setup()
  local draw_line_body = DocView.draw_line_body
  function DocView:draw_line_body(line, x, y)
    local height = draw_line_body(self, line, x, y)
    if core.active_view == self and applies(self)
      and line == self.doc:get_selection()
    then
      local commits = current(self.doc)
      local commit = commits and commits[line]
      -- Conflicts draw their actions after the line.
      local conflicted = self.doc.git_conflicts
        and #self.doc.git_conflicts.blocks > 0
      if commit and not conflicted then
        local text = commit.hash:find(NOT_COMMITTED) and "Not committed yet"
          or string.format(
            "%s, %s · %s", commit.author, blame.age(commit.time), commit.subject
          )
        local end_x, end_y = self:get_line_screen_position(
          line, #self.doc.lines[line]
        )
        renderer.draw_text(
          style.font, text, end_x + style.padding.x * 3,
          end_y + (self:get_line_height() - style.font:get_height()) / 2,
          style.dim
        )
      end
    end
    return height
  end

  core.add_thread(function()
    while true do
      core.try(update)
      coroutine.yield(0.2)
    end
  end)
end

return blame
