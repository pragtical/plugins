-- The Source Control sidebar.
local core = require "core"
local common = require "core.common"
local config = require "core.config"
local style = require "core.style"
local View = require "core.view"
local git = require "plugins.git-lite.git"
local history = require "plugins.git-lite.history"
local conflicts = require "plugins.git-lite.conflicts"
local model = require "plugins.git-lite.model"
local diff = require "plugins.git-lite.ui.diff"
local CommitBox = require "plugins.git-lite.ui.commitbox"
local actions_module = require "plugins.git-lite.ui.actions"
local actions = actions_module

local SECTIONS = {
  { key = "conflicts", label = "Merge Changes" },
  { key = "staged", label = "Staged Changes" },
  { key = "changes", label = "Changes" },
}
local STASHES = { key = "stashes", label = "Stashes" }
local TAGS = { key = "tags", label = "Tags" }
local REMOTES = { key = "remotes", label = "Remotes" }
local HISTORY = { key = "history", label = "History" }
local HISTORY_STEP = 100

---An address without the password it may carry.
local function sidebar_url(url)
  return (url:gsub("^(%a[%w+.-]*://)[^/@]*@", "%1"))
end

---@class plugins.git-lite.sidebar : core.view
local Sidebar = View:extend()

function Sidebar:__tostring() return "GitSidebar" end

function Sidebar:new()
  Sidebar.super.new(self)
  self.scrollable = true
  self.visible = true
  self.target_size = config.plugins["git-lite"].size
  self.init_size = true
  self.input = CommitBox()
  self.collapsed = { history = true, stashes = true, tags = true, remotes = true }
  self.expanded = {} -- Commits showing their files, by hash
  self.files = {} -- Files of commits, by hash
  self.rows = {}
  self.buttons = {}
  self.mouse = { x = -1, y = -1 }
  self.top = 0
end

function Sidebar:get_name()
  return "Source Control"
end

function Sidebar:set_target_size(axis, value)
  if axis == "x" then
    -- A shared pane keeps a single width for both views.
    if self.tree then return self.tree:set_target_size(axis, value) end
    self.target_size = value
    return true
  end
end

function Sidebar:get_target_width()
  if self.tree then
    return self.tree.visible and self.tree.target_size or 0
  end
  return self.visible and self.target_size or 0
end

function Sidebar:on_scale_change(new_scale, prev_scale)
  self.target_size = self.target_size / prev_scale * new_scale
end

local function row_height()
  return style.font:get_height() + style.padding.y
end

---Rebuild the list only when the repository or the folding changes.
function Sidebar:build_rows()
  local repo = model.current
  local version = repo and repo.version
  local history_version = repo and repo.history_version
  if repo == self.rows_repo and version == self.rows_version
    and history_version == self.rows_history and not self.rows_dirty
  then
    return
  end
  self.rows_repo, self.rows_version, self.rows_dirty = repo, version, false
  self.rows_history = history_version
  self.rows = {}
  if not repo then return end
  for _, section in ipairs(SECTIONS) do
    local entries = repo[section.key]
    if section.key == "changes" or #entries > 0 then
      table.insert(self.rows, { section = section, count = #entries })
      if not self.collapsed[section.key] then
        for _, entry in ipairs(entries) do
          table.insert(self.rows, { entry = entry, kind = section.key })
        end
      end
    end
  end
  self:build_stashes(repo)
  self:build_tags(repo)
  self:build_remotes(repo)
  self:build_history(repo)
end

function Sidebar:build_tags(repo)
  table.insert(self.rows, { section = TAGS, count = #repo.tags })
  if self.collapsed.tags then return end
  for _, tag in ipairs(repo.tags) do
    table.insert(self.rows, { tag = tag })
    if self.expanded[tag.hash] then self:build_files(tag) end
  end
end

---@param name string
---@param delete? boolean Remove it from the remote instead
function Sidebar:push_tag(name, delete)
  local repo = model.current
  local function run()
    local label = (delete and "delete remote tag " or "push tag ") .. name
    repo:operate(label, function(job)
      return git.push_tag(repo.root, name, delete, job)
    end, function() core.log("Git: %s finished", label) end)
  end
  if not delete then return run() end
  core.nag_view:show(
    "Delete Remote Tag",
    "Delete the tag " .. name .. " from the remote, for everyone?",
    {
      { text = "Delete", default_yes = false },
      { text = "Cancel", default_no = true },
    },
    function(item) if item.text == "Delete" then run() end end
  )
end

---@param name string
function Sidebar:delete_tag(name)
  local repo = model.current
  core.nag_view:show(
    "Delete Tag",
    "Delete the local tag " .. name .. "?",
    {
      { text = "Delete", default_yes = false },
      { text = "Cancel", default_no = true },
    },
    function(item)
      if item.text == "Delete" then
        repo:operate("delete tag", function()
          return git.delete_tag(repo.root, name)
        end)
      end
    end
  )
end

function Sidebar:build_remotes(repo)
  table.insert(self.rows, { section = REMOTES, count = #repo.remotes })
  if self.collapsed.remotes then return end
  for _, remote in ipairs(repo.remotes) do
    table.insert(self.rows, { remote = remote })
  end
end

---Show the commits of one file, or of everything without a path.
---@param repo plugins.git-lite.repo
---@param path? string
function Sidebar:show_history(repo, path)
  model.current = repo
  if repo.history_path ~= path then
    repo.history_path, repo.history, repo.history_key = path, nil, nil
    repo.history_limit = HISTORY_STEP
    repo.history_version = repo.history_version + 1
  end
  self.collapsed.history = false
  self.rows_dirty = true
  self.scroll_pending = true
  repo.history_wanted = true
  repo:refresh()
end

function Sidebar:build_stashes(repo)
  if #repo.stashes == 0 then return end
  table.insert(self.rows, { section = STASHES, count = #repo.stashes })
  if self.collapsed.stashes then return end
  for _, stash in ipairs(repo.stashes) do
    table.insert(self.rows, { stash = stash })
    if self.expanded[stash.hash] then
      self:build_files(stash)
    end
  end
end

---Rows for the files of an unfolded commit or stash.
function Sidebar:build_files(commit, graph)
  local files = self.files[commit.hash]
  if not files then
    table.insert(self.rows, { message = "Loading…", graph = graph })
  elseif #files == 0 then
    table.insert(self.rows, { message = "No changed files", graph = graph })
  else
    for _, file in ipairs(files) do
      table.insert(self.rows, {
        file = file, of = file.commit or commit, graph = graph
      })
    end
  end
end

function Sidebar:build_history(repo)
  local path = repo.history_path
  table.insert(self.rows, {
    section = HISTORY,
    label = path and "History: " .. common.basename(path) or nil,
  })
  if self.collapsed.history then return end
  if not repo.history then
    table.insert(self.rows, { message = "Loading…" })
    return
  end
  if #repo.history == 0 then
    table.insert(self.rows, {
      message = path and "No commits for this file" or "No commits yet"
    })
    return
  end
  local lanes = 1
  for _, commit in ipairs(repo.history) do
    lanes = math.max(lanes, commit.graph.width)
    table.insert(self.rows, { commit = commit })
    if self.expanded[commit.hash] then
      self:build_files(commit, commit.graph)
    end
  end
  self.lanes = math.min(lanes, 6)
  if #repo.history >= repo.history_limit then
    table.insert(self.rows, { message = "Load more…", more = true })
  end
end

---Fold or unfold the history, reading it when first shown.
function Sidebar:toggle_history()
  local repo = model.current
  if not repo then return end
  self.collapsed.history = not self.collapsed.history
  self.rows_dirty = true
  if not self.collapsed.history then
    repo.history_wanted = true
    repo:refresh()
  end
end

function Sidebar:scroll_to_history()
  self:build_rows()
  for i, row in ipairs(self.rows) do
    if row.section == HISTORY then
      self.scroll.to.y = (i - 1) * row_height()
    end
  end
end

function Sidebar:toggle_commit(commit)
  local repo = model.current
  local hash = commit.hash
  self.expanded[hash] = not self.expanded[hash] or nil
  self.rows_dirty = true
  if self.expanded[hash] and not self.files[hash] then
    core.add_thread(function()
      local files, err = history.files(repo.root, commit)
      if not files then core.warn("Git: cannot list files: %s", err) end
      -- A stash keeps untracked files in a commit of their own.
      local untracked = commit.ref and commit.parents[3]
      if files and untracked then
        local holder = { hash = untracked, parents = {} }
        for _, file in ipairs(history.files(repo.root, holder) or {}) do
          file.commit = holder
          files[#files + 1] = file
        end
      end
      self.files[hash] = files or {}
      self.rows_dirty = true
      core.redraw = true
    end)
  end
end

function Sidebar:get_scrollable_size()
  return self.top + #self.rows * row_height() + style.padding.y
end

-- Operations ----------------------------------------------------------------

local function confirm_discard(repo, entries)
  local safe, untracked = {}, 0
  for _, entry in ipairs(entries) do
    if git.can_discard(entry) then
      safe[#safe + 1] = entry
      if entry.y == "?" then untracked = untracked + 1 end
    end
  end
  if #safe == 0 then return end
  local message
  if #safe == 1 then
    message = untracked == 1
      and string.format("Permanently delete untracked file %s?", safe[1].path)
      or string.format("Discard unstaged changes in %s?", safe[1].path)
  else
    message = string.format("Discard unstaged changes in %d files?", #safe)
    if untracked > 0 then
      message = message .. string.format(
        " %d untracked file(s) will be permanently deleted.", untracked
      )
    end
  end
  core.nag_view:show("Discard Changes", message, {
    { text = "Discard", default_yes = false },
    { text = "Cancel", default_no = true },
  }, function(item)
    if item.text == "Discard" then
      repo:operate("discard", function() return git.discard(repo.root, safe) end)
    end
  end)
end

function Sidebar:stage(entries)
  local repo = model.current
  if not repo or #entries == 0 then return end
  repo:operate("stage", function() return git.stage(repo.root, entries) end)
end

---Stage a conflicted file, asking first if it does not look resolved.
function Sidebar:mark_resolved(entry)
  local repo = model.current
  local filename = repo:absolute(entry.path)
  local open
  for _, doc in ipairs(core.docs) do
    if doc.abs_filename == filename then open = doc end
  end

  local lines = open and open.lines
  if not lines then
    lines = {}
    local file = io.open(filename, "rb")
    if file then
      for line in file:lines() do lines[#lines + 1] = line end
      file:close()
    end
  end

  local question
  if #conflicts.parse(lines) > 0 then
    question = entry.path .. " still has conflict markers."
  elseif open and open:is_dirty() then
    question = entry.path .. " has unsaved changes."
  else
    return self:stage({ entry })
  end
  local dirty = open and open:is_dirty()
  local yes = dirty and "Save and Stage" or "Stage Anyway"
  core.nag_view:show("Mark Resolved", question, {
    { text = yes, default_yes = false },
    { text = "Cancel", default_no = true },
  }, function(item)
    if item.text ~= yes then return end
    if dirty then open:save() end
    self:stage({ entry })
  end)
end

---Resolve a conflict over a deleted file by removing it.
function Sidebar:delete_conflicted(entry)
  local repo = model.current
  core.nag_view:show(
    "Resolve by Deleting",
    string.format("Delete %s and mark the conflict resolved?", entry.path),
    {
      { text = "Delete", default_yes = false },
      { text = "Cancel", default_no = true },
    },
    function(item)
      if item.text == "Delete" then
        repo:operate("delete", function()
          return git.remove(repo.root, entry.path)
        end)
      end
    end
  )
end

---Continue, skip or abort an interrupted merge, rebase, cherry-pick or revert.
---@param action "continue"|"skip"|"abort"
function Sidebar:resolve_operation(action)
  local repo = model.current
  local operation = repo and repo.operation
  if not operation then return end
  if action == "continue" and #repo.conflicts > 0 then
    core.warn("Git: resolve all conflicts before continuing")
    return
  end
  local function run()
    repo:operate(action .. " " .. operation, function()
      local ok, err = git.resolve_operation(repo.root, operation, action)
      -- The next commit of a rebase may conflict as well.
      if not ok and action ~= "abort" then
        local status = git.status(repo.root)
        if status and #status.conflicts > 0 then
          core.warn("Git: there are more conflicts to resolve")
          return true
        end
      end
      return ok, err
    end)
  end
  if action == "continue" then return run() end
  core.nag_view:show(
    action == "abort" and "Abort " .. operation or "Skip Commit",
    action == "abort"
      and "Abort the " .. operation .. " and discard its conflict resolutions?"
      or "Leave out this commit and discard its conflict resolutions?",
    {
      { text = action == "abort" and "Abort" or "Skip", default_yes = false },
      { text = "Cancel", default_no = true },
    },
    function(item) if item.text ~= "Cancel" then run() end end
  )
end

---Offer git's prepared message while a merge or cherry-pick is pending.
function Sidebar:prefill_message()
  local repo = model.current
  local pending = repo and repo.operation and repo.operation ~= "rebase"
    and repo.git_dir .. PATHSEP .. "MERGE_MSG" or nil
  if pending == self.prefilled_from then return end
  if pending and self.input:get_message() == "" then
    local file = io.open(pending, "rb")
    if not file then return end
    local text = file:read("*a"):gsub("\r\n", "\n")
    file:close()
    text = ("\n" .. text):gsub("\n#[^\n]*", ""):gsub("^\n+", ""):gsub("%s+$", "")
    self.input:set_message(text)
    self.prefilled = self.input:get_message()
  elseif self.input:get_message() == self.prefilled then
    self.input:set_message("")
  end
  self.prefilled_from = pending
end

function Sidebar:unstage(entries)
  local repo = model.current
  if not repo or #entries == 0 then return end
  repo:operate("unstage", function() return git.unstage(repo.root, entries) end)
end

---Commit the staged changes, offering to stage everything if there are none.
function Sidebar:commit()
  local repo = model.current
  if not repo or repo.busy then return end
  local message = self.input:get_message()
  if #repo.conflicts > 0 then
    core.warn("Git: resolve the merge conflicts before committing")
    return
  end
  if message == "" then
    core.warn("Git: enter a commit message")
    self:focus_input()
    return
  end

  local function run(stage_all)
    local submitted = self.input.doc:get_change_id()
    repo:operate("commit", function()
      if stage_all then
        local ok, err = git.stage(repo.root, repo.changes)
        if not ok then return false, err end
      end
      return git.commit(repo.root, message)
    end, function()
      core.log("Git: committed to %s", repo.branch)
      -- Keep anything typed while the commit was running.
      if self.input.doc:get_change_id() == submitted then
        self.input:set_message("")
      end
    end)
  end

  if #repo.staged > 0 or repo.merging then
    run(false)
  elseif #repo.changes > 0 then
    core.nag_view:show(
      "Nothing Staged",
      "Stage all changes and commit them?",
      {
        { text = "Commit All", default_yes = true },
        { text = "Cancel", default_no = true },
      },
      function(item) if item.text == "Commit All" then run(true) end end
    )
  else
    core.warn("Git: there is nothing to commit")
  end
end

---Ask for a message and stash the changes.
---@param untracked? boolean
function Sidebar:stash(untracked)
  local repo = model.current
  if not repo then return end
  core.command_view:enter("Stash Message (optional)", {
    submit = function(text)
      repo:operate("stash", function()
        return git.stash_push(repo.root, text, untracked)
      end)
    end,
  })
end

---@param action "apply"|"pop"|"drop"
---@param stash plugins.git-lite.stash
function Sidebar:use_stash(action, stash)
  local repo = model.current
  if not repo then return end
  local function run()
    repo:operate(action .. " stash", function()
      local ok, err = git.stash(repo.root, action, stash)
      if not ok then
        local status = git.status(repo.root)
        if status and #status.conflicts > 0 then
          core.warn("Git: the stash conflicts, it has been kept")
          return true
        end
      end
      return ok, err
    end)
  end
  if action ~= "drop" then return run() end
  core.nag_view:show(
    "Drop Stash",
    string.format("Permanently delete \"%s\"?", stash.subject),
    {
      { text = "Drop", default_yes = false },
      { text = "Cancel", default_no = true },
    },
    function(item) if item.text == "Drop" then run() end end
  )
end

---@param name string
function Sidebar:remove_remote(name)
  local repo = model.current
  core.nag_view:show(
    "Remove Remote",
    "Remove the remote " .. name .. " and its remote-tracking branches?",
    {
      { text = "Remove", default_yes = false },
      { text = "Cancel", default_no = true },
    },
    function(item)
      if item.text == "Remove" then
        repo:operate("remove remote", function()
          return git.remove_remote(repo.root, name)
        end)
      end
    end
  )
end

function Sidebar:focus_input()
  core.set_active_view(self.input)
end

function Sidebar:select_repository()
  if #model.list < 2 then return end
  core.command_view:enter("Select Repository", {
    submit = function(text, item)
      for _, repo in ipairs(model.list) do
        if repo.root == (item and item.info or text) then
          model.current = repo
          if not self.collapsed.history then repo.history_wanted = true end
          repo:refresh()
          self.scroll.to.y = 0
          return
        end
      end
    end,
    suggest = function(text)
      local items = {}
      for _, repo in ipairs(model.list) do
        if repo.root:lower():find(text:lower(), 1, true) then
          items[#items + 1] = { text = repo.root, info = repo.root }
        end
      end
      return items
    end,
  })
end

function Sidebar:row_actions(row)
  local repo = model.current
  local actions = {}
  local function add(label, hint, fn)
    actions[#actions + 1] = { label = label, hint = hint, action = fn }
  end
  if row.tag then
    local name = row.tag.name
    add("Push", "Push the tag", function() self:push_tag(name) end)
    add("×", "Delete the tag", function() self:delete_tag(name) end)
  elseif row.remote then
    local name = row.remote.name
    add("Fetch", "Fetch " .. name, function()
      repo:operate("fetch " .. name, function(job)
        return git.fetch(repo.root, job, name)
      end)
    end)
    add("×", "Remove the remote", function() self:remove_remote(name) end)
  elseif row.stash then
    local stash = row.stash
    add("Apply", "Apply and keep the stash", function()
      self:use_stash("apply", stash)
    end)
    add("Pop", "Apply and remove the stash", function()
      self:use_stash("pop", stash)
    end)
    add("×", "Drop the stash", function() self:use_stash("drop", stash) end)
  elseif row.commit then
    local hash = row.commit.hash
    add(hash:sub(1, 7), "Copy commit hash", function()
      system.set_clipboard(hash)
      core.log("Git: copied %s", hash)
    end)
  elseif row.entry then
    local entry = row.entry
    if row.kind == "staged" then
      add("−", "Unstage", function() self:unstage({ entry }) end)
    else
      if git.can_discard(entry) then
        add("×", "Discard changes", function() confirm_discard(repo, { entry }) end)
      end
      if row.kind ~= "conflicts" then
        add("+", "Stage", function() self:stage({ entry }) end)
      else
        if entry.x == "D" or entry.y == "D" then
          add("×", "Delete the file", function() self:delete_conflicted(entry) end)
        end
        add("+", "Mark resolved", function() self:mark_resolved(entry) end)
      end
    end
  elseif not row.section then
    return actions
  elseif row.section == TAGS then
    add("+", "Tag the current commit", function()
      actions_module.create_tag(repo)
    end)
  elseif row.section == REMOTES then
    add("+", "Add a remote", function() actions_module.add_remote(repo) end)
  elseif row.section == HISTORY and repo.history_path then
    add("×", "Show the history of all files", function()
      self:show_history(repo)
    end)
  elseif row.section.key == "staged" then
    add("−", "Unstage all", function() self:unstage(repo.staged) end)
  elseif row.section.key == "changes" and row.count > 0 then
    add("Stash", "Stash all changes, untracked files included", function()
      self:stash(true)
    end)
    add("×", "Discard all changes", function() confirm_discard(repo, repo.changes) end)
    add("+", "Stage all changes", function() self:stage(repo.changes) end)
  end
  return actions
end

-- Input ----------------------------------------------------------------------

local function inside(rect, x, y)
  return rect and x >= rect.x and x < rect.x + rect.w
    and y >= rect.y and y < rect.y + rect.h
end

function Sidebar:over_input(x, y)
  local input = self.input
  return model.current and inside({
    x = input.position.x, y = input.position.y,
    w = input.size.x, h = input.size.y,
  }, x, y)
end

function Sidebar:button_at(x, y)
  -- Later buttons are drawn above earlier ones.
  for i = #self.buttons, 1, -1 do
    if inside(self.buttons[i], x, y) then return self.buttons[i] end
  end
end

function Sidebar:row_at(x, y)
  if x < self.position.x or x >= self.position.x + self.size.x
    or y < self.position.y + self.top or y >= self.position.y + self.size.y
  then
    return
  end
  local offset = y - (self.position.y + self.top - self.scroll.y)
  return self.rows[math.floor(offset / row_height()) + 1]
end

function Sidebar:on_mouse_pressed(button, x, y, clicks)
  if Sidebar.super.on_mouse_pressed(self, button, x, y, clicks) then
    return true
  end
  if self:over_input(x, y) then
    core.set_active_view(self.input)
    self.selecting_input = true
    self.input:on_mouse_pressed(button, x, y, clicks)
    return true
  end
  if button ~= "left" then return true end
  local hit = self:button_at(x, y)
  if hit then
    hit.action()
    return true
  end
  local row = self:row_at(x, y)
  if not row then return true end
  local repo = model.current
  if row.entry then
    diff.open(repo, row.entry, row.kind)
    if row.kind == "conflicts" then
      local view = core.active_view
      if view.doc and view.doc.abs_filename == repo:absolute(row.entry.path) then
        view.doc:set_selection(1, 1)
        conflicts.jump(view, 1)
      end
    end
  elseif row.commit then
    -- In the history of a file there is only that file to show.
    if row.commit.file then
      diff.open_commit(repo, row.commit, row.commit.file)
    else
      self:toggle_commit(row.commit)
    end
  elseif row.stash then
    self:toggle_commit(row.stash)
  elseif row.tag then
    self:toggle_commit(row.tag)
  elseif row.file then
    diff.open_commit(repo, row.of, row.file)
  elseif row.more then
    repo.history_limit = repo.history_limit + HISTORY_STEP
    repo:refresh()
  elseif row.section == HISTORY then
    self:toggle_history()
  elseif row.section then
    self.collapsed[row.section.key] = not self.collapsed[row.section.key]
    self.rows_dirty = true
  end
  core.redraw = true
  return true
end

function Sidebar:on_mouse_released(...)
  Sidebar.super.on_mouse_released(self, ...)
  if self.selecting_input then
    self.selecting_input = false
    self.input:on_mouse_released(...)
  end
end

function Sidebar:on_mouse_moved(x, y, dx, dy)
  self.mouse.x, self.mouse.y = x, y
  if self.selecting_input then
    self.input:on_mouse_moved(x, y, dx, dy)
    return true
  end
  if Sidebar.super.on_mouse_moved(self, x, y, dx, dy) then
    self.cursor = "arrow"
    return true
  end
  local hit = self:button_at(x, y)
  self.cursor = self:over_input(x, y) and "ibeam" or hit and "hand" or "arrow"
  local hint = hit and hit.hint
  if not hint then
    local row = self:row_at(x, y)
    if row and row.commit then
      local commit = row.commit
      hint = string.format(
        "%s  %s  %s  %s", commit.hash:sub(1, 7), commit.date, commit.author,
        commit.subject
      )
      if #commit.refs > 0 then
        hint = hint .. "  (" .. table.concat(commit.refs, ", ") .. ")"
      end
    else
      local item = row and (row.entry or row.file)
      local stash = row and row.stash
      local remote = row and row.remote
      local tag = row and row.tag
      hint = item and item.path
        or tag and string.format(
          "%s  %s  %s", tag.name, tag.hash:sub(1, 7), tag.subject
        )
        or remote and sidebar_url(remote.url)
        or stash and string.format(
          "%s  %s  %s", stash.ref, stash.age, stash.subject
        )
    end
  end
  self:set_hint(hint)
  core.redraw = true
end

function Sidebar:set_hint(hint)
  if hint == self.hint then return end
  self.hint = hint
  if not core.status_view then return end
  if hint then
    core.status_view:show_tooltip(hint)
  else
    core.status_view:remove_tooltip()
  end
end

function Sidebar:on_mouse_left()
  Sidebar.super.on_mouse_left(self)
  self.mouse.x, self.mouse.y = -1, -1
  self:set_hint(nil)
  core.redraw = true
end

function Sidebar:on_mouse_wheel(y, x)
  if self:over_input(self.mouse.x, self.mouse.y) then
    local input = self.input
    input.scroll.to.y = input.scroll.to.y
      - y * input:get_line_height() * 3
    return true
  end
end

-- Update and drawing ---------------------------------------------------------

function Sidebar:update()
  local dest = common.round(self:get_target_width())
  if self.init_size then
    self.size.x = dest
    self.init_size = false
  elseif self.size.x ~= dest then
    self:move_towards(self.size, "x", dest, nil, "git")
    self.size.x = common.round(self.size.x)
    if math.abs(dest - self.size.x) <= 2 then self.size.x = dest end
  end

  if dest == 0 and core.active_view == self.input then
    core.set_active_view(core.root_view:get_primary_node().active_view)
  end

  self:build_rows()
  -- Scroll once the rows to scroll to have been read.
  if self.scroll_pending and model.current and model.current.history then
    self.scroll_pending = false
    self:scroll_to_history()
  end

  local pad = style.padding.x
  local line = row_height()
  self.input.position.x = self.position.x + pad
  self.input.position.y = self.position.y + line * 2
  self.input.size.x = math.max(0, self.size.x - pad * 2)
  self.input.size.y = self.input:get_preferred_height()
  if model.current then
    self:prefill_message()
    self.input:update()
    self.top = line * 2 + self.input.size.y + line + style.padding.y * 3
    if model.current.operation then self.top = self.top + line * 2 end
  else
    self.top = 0
  end

  Sidebar.super.update(self)
end

local function status_color(entry, letter)
  if entry.conflicted or letter == "D" then return style.error end
  if letter == "A" or letter == "U" or letter == "R" or letter == "C" then
    return style.good
  end
  return style.warn
end

---Draw text cut short with an ellipsis when it does not fit.
local function draw_clipped(font, color, text, x, y, width, height)
  if width <= 0 then return x end
  if font:get_width(text) > width then
    while #text > 0 and font:get_width(text .. "…") > width do
      -- Remove one complete UTF-8 character.
      text = text:gsub("[^\128-\191][\128-\191]*$", "")
    end
    text = text .. "…"
  end
  return common.draw_text(font, color, text, "left", x, y, 0, height)
end

function Sidebar:add_button(rect)
  self.buttons[#self.buttons + 1] = rect
  return inside(rect, self.mouse.x, self.mouse.y)
end

function Sidebar:draw_row(row, y, h)
  local x, w = self.position.x, self.size.x
  local pad = style.padding.x
  local hovered = self:row_at(self.mouse.x, self.mouse.y) == row
  if hovered then
    renderer.draw_rect(x, y, w, h, style.line_highlight)
  end

  local right = x + w - math.max(pad, style.expanded_scrollbar_size + SCALE)
  if row.tag then
    if hovered then right = self:draw_actions(row, y, h, right) end
    local left = draw_clipped(
      style.font, hovered and style.accent or style.text, row.tag.name,
      x + pad * 2, y, right - x - pad * 2, h
    ) + pad / 2
    draw_clipped(
      style.font, style.dim, row.tag.subject, left, y, right - left, h
    )
    return
  elseif row.remote then
    if hovered then right = self:draw_actions(row, y, h, right) end
    local left = draw_clipped(
      style.font, hovered and style.accent or style.text, row.remote.name,
      x + pad * 2, y, right - x - pad * 2, h
    ) + pad / 2
    draw_clipped(
      style.font, style.dim, sidebar_url(row.remote.url),
      left, y, right - left, h
    )
    return
  elseif row.stash then
    if hovered then right = self:draw_actions(row, y, h, right) end
    local left = x + pad * 2
    draw_clipped(
      style.font, hovered and style.accent or style.text, row.stash.subject,
      left, y, right - left, h
    )
    return
  elseif row.commit then
    self:draw_commit(row, y, h, hovered, right)
    return
  elseif row.message or row.file then
    self:draw_commit_child(row, y, h, hovered, right)
    return
  end
  if row.entry then
    local entry = row.entry
    local letter = row.kind == "staged" and entry.x or entry.y
    if entry.conflicted then letter = "!" elseif letter == "?" then letter = "U" end
    local lw = math.max(style.font:get_width(letter), style.font:get_width("M"))
    right = right - lw
    common.draw_text(
      style.font, status_color(entry, letter), letter, "center", right, y, lw, h
    )
  elseif row.count then
    local label = tostring(row.count)
    local cw = style.font:get_width(label) + pad
    right = right - cw
    renderer.draw_rect(right, y + h * 0.15, cw, h * 0.7, style.selection)
    common.draw_text(style.font, style.accent, label, "center", right, y, cw, h)
  end
  right = right - pad / 2

  if hovered then right = self:draw_actions(row, y, h, right) end

  local left = x + pad / 2
  if row.entry then
    left = left + pad * 1.5
    local path = row.entry.path:gsub("/$", "")
    local directory, name = path:match("^(.*)/([^/]*)$")
    local color = hovered and style.accent or style.text
    left = draw_clipped(style.font, color, name or path, left, y, right - left, h)
    if directory then
      left = left + pad / 2
      draw_clipped(style.font, style.dim, directory, left, y, right - left, h)
    end
  else
    local chevron = self.collapsed[row.section.key] and "+" or "-"
    common.draw_text(
      style.icon_font, style.text, chevron, "center", left, y, pad * 1.5, h
    )
    left = left + pad * 1.5
    draw_clipped(
      style.font, style.accent, row.label or row.section.label,
      left, y, right - left, h
    )
  end
end

---Draw the buttons of a hovered row, returning where they begin.
function Sidebar:draw_actions(row, y, h, right)
  local actions = self:row_actions(row)
  for i = #actions, 1, -1 do
    local action = actions[i]
    local w = math.max(h, style.font:get_width(action.label) + style.padding.x)
    right = right - w
    local over = self:add_button({
      x = right, y = math.max(y, self.position.y + self.top), w = w,
      h = h - math.max(0, self.position.y + self.top - y),
      action = action.action, hint = action.hint,
    })
    if over then renderer.draw_rect(right, y, w, h, style.selection) end
    common.draw_text(
      style.font, over and style.accent or style.text, action.label,
      "center", right, y, w, h
    )
  end
  return right - style.padding.x / 2
end

local function lane_step()
  return math.floor(10 * SCALE)
end

local function lane_color(lane)
  local colors = { style.accent, style.good, style.warn, style.error, style.dim }
  return colors[(lane - 1) % #colors + 1]
end

function Sidebar:graph_width()
  return (self.lanes or 1) * lane_step() + style.padding.x
end

---Draw the lines and the dot of a commit, or only the lines passing under it.
function Sidebar:draw_graph(graph, y, h, commit)
  local x = self.position.x + style.padding.x / 2
  local step, width = lane_step(), math.max(1, math.floor(2 * SCALE))
  local middle = y + math.floor(h / 2)
  local function center(lane)
    return x + (lane - 1) * step + math.floor(step / 2)
  end
  local function vertical(lane, from, to, color)
    renderer.draw_rect(center(lane), from, width, to - from, color)
  end
  -- A line from one lane to another turns in the middle of the given span.
  local function edge(from, to, top, bottom, color)
    local turn = math.floor((top + bottom) / 2)
    local a, b = center(from), center(to)
    vertical(from, top, turn, color)
    renderer.draw_rect(math.min(a, b), turn, math.abs(b - a) + width, width, color)
    vertical(to, turn, bottom, color)
  end

  core.push_clip_rect(self.position.x, y, self:graph_width(), h)
  if not commit then
    for _, lane in ipairs(graph.below) do
      vertical(lane, y, y + h, lane_color(lane))
    end
  else
    for _, item in ipairs(graph.edges) do
      edge(item[1], item[2], y, y + h, lane_color(item[1]))
    end
    if graph.incoming then
      vertical(graph.lane, y, middle, lane_color(graph.lane))
    end
    for _, lane in ipairs(graph.parents) do
      edge(graph.lane, lane, middle, y + h, lane_color(lane))
    end
    local size = math.floor(7 * SCALE)
    renderer.draw_rect(
      center(graph.lane) + math.floor(width / 2) - math.floor(size / 2),
      middle - math.floor(size / 2), size, size, lane_color(graph.lane)
    )
  end
  core.pop_clip_rect()
end

function Sidebar:draw_commit(row, y, h, hovered, right)
  local commit, pad = row.commit, style.padding.x
  self:draw_graph(commit.graph, y, h, true)
  local left = self.position.x + self:graph_width()
  if hovered then
    right = self:draw_actions(row, y, h, right)
  elseif #commit.refs > 0 then
    local label = commit.refs[1]
    if #commit.refs > 1 then label = label .. " +" .. (#commit.refs - 1) end
    local w = math.min(style.font:get_width(label) + pad, (right - left) * 0.45)
    if w > pad * 2 then
      right = right - w
      renderer.draw_rect(right, y + h * 0.12, w, h * 0.76, style.selection)
      draw_clipped(style.font, style.accent, label, right + pad / 2, y, w - pad, h)
      right = right - pad / 2
    end
  end
  draw_clipped(
    style.font, hovered and style.accent or style.text, commit.subject,
    left, y, right - left, h
  )
end

---Rows under a commit, and notes such as the one to load more.
function Sidebar:draw_commit_child(row, y, h, hovered, right)
  local pad = style.padding.x
  local left = self.position.x + pad * 3
  if row.graph then
    self:draw_graph(row.graph, y, h)
    left = self.position.x + self:graph_width() + pad
  end
  local file = row.file
  if not file then
    draw_clipped(
      style.font, hovered and row.more and style.accent or style.dim,
      row.message, left, y, right - left, h
    )
    return
  end
  local lw = style.font:get_width("M")
  right = right - lw
  common.draw_text(
    style.font, status_color(file, file.status), file.status, "center",
    right, y, lw, h
  )
  right = right - pad / 2
  local directory, name = file.path:match("^(.*)/([^/]*)$")
  left = draw_clipped(
    style.font, hovered and style.accent or style.text, name or file.path,
    left, y, right - left, h
  )
  if directory then
    left = left + pad / 2
    draw_clipped(style.font, style.dim, directory, left, y, right - left, h)
  end
end

---A text button in the fixed part of the sidebar.
function Sidebar:draw_button(label, x, y, w, h, hint, action, background)
  local over = self:add_button({
    x = x, y = y, w = w, h = h, action = action, hint = hint
  })
  if over or background then
    renderer.draw_rect(x, y, w, h, over and style.selection or background)
  end
  common.draw_text(
    style.font, over and style.accent or style.text, label, "center", x, y, w, h
  )
end

function Sidebar:draw_header(repo)
  local x, y, w = self.position.x, self.position.y, self.size.x
  local pad, line = style.padding.x, row_height()

  local bw = style.font:get_width("Refresh") + pad
  local right = x + w - pad / 2 - bw
  self:draw_button("Refresh", right, y, bw, line, "Reload repository status",
    function()
      model.sync(true)
      model.refresh()
    end)
  local heading = "SOURCE CONTROL"
  if style.font:get_width(heading) > right - x - pad then heading = "GIT" end
  draw_clipped(style.font, style.dim, heading, x + pad, y, right - x - pad, line)

  if not repo then
    draw_clipped(
      style.font, style.text, "No Git repository is open.",
      x + pad, y + line, w - pad * 2, line
    )
    return
  end

  local edge = x + w - pad / 2
  if repo.loaded then
    local label, hint, action
    if repo.busy then
      label, hint, action = "Cancel", "Cancel " .. repo.activity, actions.cancel
    elseif not repo.upstream then
      label, hint, action = "Publish", "Push and track this branch", actions.sync
    else
      label = "Sync"
      if repo.behind > 0 then label = label .. " ↓" .. repo.behind end
      if repo.ahead > 0 then label = label .. " ↑" .. repo.ahead end
      hint, action = "Pull from and push to " .. repo.upstream, actions.sync
    end
    local sw = style.font:get_width(label) + pad
    edge = edge - sw
    self:draw_button(label, edge, y + line, sw, line, hint, action)
  end

  local left = x + pad
  local name_end = draw_clipped(
    style.font, style.accent, repo.name, left, y + line, edge - left, line
  )
  if #model.list > 1 then
    self:add_button({
      x = left, y = y + line, w = math.max(0, name_end - left), h = line,
      hint = "Select repository",
      action = function() self:select_repository() end,
    })
  end
  left = name_end + pad / 2
  local branch = repo.loaded and repo.branch or "Loading…"
  local bw = math.min(style.font:get_width(branch) + pad, edge - left)
  if bw > pad then
    local over = self:add_button({
      x = left, y = y + line, w = bw, h = line,
      hint = "Switch branch", action = actions.checkout,
    })
    if over then renderer.draw_rect(left, y + line, bw, line, style.selection) end
    draw_clipped(
      style.font, over and style.accent or style.text, branch,
      left + pad / 2, y + line, bw - pad, line
    )
  end

  local input = self.input
  core.push_clip_rect(input.position.x, input.position.y, input.size.x, input.size.y)
  input:draw()
  if input:get_message() == "" and core.active_view ~= input then
    local gw = input:get_gutter_width()
    draw_clipped(
      style.font, style.dim, "Commit message",
      input.position.x + gw, input.position.y + style.padding.y,
      input.size.x - gw, input:get_line_height()
    )
  end
  core.pop_clip_rect()

  local by = input.position.y + input.size.y + style.padding.y
  local label = repo.busy and repo.activity .. "…" or "Commit"
  self:draw_button(label, x + pad, by, math.max(0, w - pad * 2), line,
    "Commit (ctrl+return in the message box)",
    function() self:commit() end, style.line_highlight)

  if repo.error then
    draw_clipped(
      style.font, style.error, repo.error:match("[^\n]*"),
      x + pad, by + line, w - pad * 2, line
    )
  end

  if repo.operation then
    local oy = by + line + style.padding.y
    draw_clipped(
      style.font, style.warn, repo.operation .. " in progress",
      x + pad, oy, w - pad * 2, line
    )
    -- A merge is concluded with the commit button.
    local list = repo.operation == "merge" and { { "abort", "Abort" } }
      or { { "continue", "Continue" }, { "skip", "Skip" }, { "abort", "Abort" } }
    local left = x + pad
    for _, item in ipairs(list) do
      local action, text = item[1], item[2]
      local bw = style.font:get_width(text) + pad
      self:draw_button(text, left, oy + line, bw, line,
        text .. " the " .. repo.operation,
        function() self:resolve_operation(action) end, style.line_highlight)
      left = left + bw + pad / 2
    end
  end
end

function Sidebar:draw()
  if self.size.x <= 0 then return end
  self:draw_background(style.background2)
  self.buttons = {}
  local repo = model.current
  self:draw_header(repo)
  if repo then
    local top = self.position.y + self.top
    local height = math.max(0, self.position.y + self.size.y - top)
    local h = row_height()
    core.push_clip_rect(self.position.x, top, self.size.x, height)
    local first = math.floor(self.scroll.y / h) + 1
    for i = first, math.min(#self.rows, first + math.ceil(height / h)) do
      self:draw_row(self.rows[i], math.floor(top - self.scroll.y + (i - 1) * h), h)
    end
    core.pop_clip_rect()
  end
  self:draw_scrollbar()
end

return Sidebar
