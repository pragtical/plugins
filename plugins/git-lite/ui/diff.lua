-- Opens the differences of one changed file.
local core = require "core"
local common = require "core.common"
local git = require "plugins.git-lite.git"
local stage = require "plugins.git-lite.stage"
local diffmarkers = require "plugins.git-lite.ui.diffmarkers"

local diff = {}

local SIZE_LIMIT = 2 * 1024 * 1024
local request = 0
local preview

local function read(repo, revision, path)
  local content, err = git.read_blob(repo.root, revision, path)
  if not content then return nil, err end
  if #content > SIZE_LIMIT then return nil, "file is too large to compare" end
  if content:find("\0", 1, true) then return nil, "binary file" end
  -- Documents add their own final newline and hide the byte order mark.
  content = content:gsub("\r\n", "\n"):gsub("\n$", ""):gsub("^\239\187\191", "")
  return content
end

local function open_doc_for(filename)
  for _, doc in ipairs(core.docs) do
    if doc.abs_filename == filename then return doc end
  end
end

---Replace the previous diff tab, keeping it if it has unsaved edits.
local function show(view, title, editable)
  diffmarkers.apply(view)
  local root = core.root_view.root_node
  local old = preview
  preview = view

  view.get_name = function() return title end
  view.doc_view_a.disable_save = true
  if editable then
    local doc = view.doc_view_b.doc
    view.has_unsaved_edits = function() return doc:is_dirty() end
    view.try_close = function(_, do_close)
      if not doc:is_dirty() then return do_close() end
      core.nag_view:show(
        "Unsaved Changes",
        string.format("Discard unsaved edits of %s?", title),
        {
          { text = "Discard", default_yes = false },
          { text = "Cancel", default_no = true },
        },
        function(item) if item.text == "Discard" then do_close() end end
      )
    end
  else
    view.doc_view_b.disable_save = true
  end

  local node = old and root:get_node_for_view(old)
  if node and not (old.has_unsaved_edits and old.has_unsaved_edits()) then
    node:add_view(view, node:get_view_idx(old))
    node:remove_view(root, old)
    node:set_active_view(view)
  else
    core.root_view:get_active_node_default():add_view(view)
  end
  core.root_view.root_node:update_layout()
end

local function replace_text(doc, text)
  if doc:get_text(1, 1, math.huge, math.huge) == text then return end
  doc:remove(1, 1, math.huge, math.huge)
  doc:insert(1, 1, text)
  doc:clear_undo_redo()
end

---Reload the versions that come from git, after the repository changed.
function diff.reload(view)
  local info = view.git
  info.version = info.repo.version
  if info.kind == "staged" then
    local old = read(info.repo, "HEAD", info.orig or info.path) or ""
    local new = read(info.repo, "", info.path) or ""
    replace_text(view.doc_view_a.doc, old)
    replace_text(view.doc_view_b.doc, new)
  else
    replace_text(view.doc_view_a.doc, read(info.repo, "", info.path) or "")
  end
  core.redraw = true
end

---Make the arrows between the panes work on the index.
local function connect_arrows(view)
  local sync = view.sync
  view.sync = function(self, line, target_line, is_a)
    local info = self.git
    -- Towards the work tree, the arrow only edits the document.
    if info.kind == "changes" and is_a then
      return sync(self, line, target_line, is_a)
    end
    local changes = is_a and self.a_changes or self.b_changes
    local last = line
    while changes[last + 1] and changes[last + 1].tag == changes[line].tag do
      last = last + 1
    end
    local doc_view = is_a and self.doc_view_a or self.doc_view_b
    local target = stage.target(doc_view)
    target.ranges = { { first = line, last = last } }
    stage.run(info.kind == "staged" and "unstage" or "stage", target)
  end
end

---Compare a file of a commit with its first parent.
---@param repo plugins.git-lite.repo
---@param commit plugins.git-lite.commit
---@param file {status: string, path: string, orig?: string}
function diff.open_commit(repo, commit, file)
  request = request + 1
  local current = request
  core.add_thread(function()
    local diffview = require "plugins.diffview"
    local old, new, err = "", "", nil
    local parent = commit.parents[1]
    if file.status ~= "A" and parent then
      old, err = read(repo, parent, file.orig or file.path)
    end
    if not err and file.status ~= "D" then
      new, err = read(repo, commit.hash, file.path)
    end
    if current ~= request then return end
    if err then
      core.warn("Git: cannot compare %s: %s", file.path, err)
      return
    end
    local short = commit.hash:sub(1, 7)
    local view = diffview.string_to_string(old, new, "Parent", short, true)
    -- History is read only, the arrows have nothing to change.
    view.sync = function() end
    show(view, common.basename(file.path) .. " (" .. short .. ")")
  end)
end

---@param repo plugins.git-lite.repo
---@param entry plugins.git-lite.entry
---@param kind "staged"|"changes"|"conflicts"
function diff.open(repo, entry, kind)
  local filename = repo:absolute(entry.path)
  request = request + 1
  local current = request

  if kind == "conflicts" or entry.y == "?" and kind == "changes" then
    local info = system.get_file_info(filename)
    if info and info.type == "file" then core.open_file(filename) end
    return
  end

  core.add_thread(function()
    local diffview = require "plugins.diffview"
    local name = common.basename(filename)
    local old, new, err = "", "", nil
    local view, title, editable

    if kind == "staged" then
      if entry.x ~= "A" then
        old, err = read(repo, "HEAD", entry.x == "R" and entry.orig or entry.path)
      end
      if not err and entry.x ~= "D" then new, err = read(repo, "", entry.path) end
    elseif entry.y ~= "A" then
      old, err = read(repo, "", entry.path)
    end

    if current ~= request then return end
    if err then
      core.warn("Git: cannot compare %s: %s", entry.path, err)
      return
    end

    if kind == "staged" then
      title = name .. " (Index)"
      view = diffview.string_to_string(old, new, "HEAD", "Index", true)
    else
      title = name .. " (Working Tree)"
      local info = system.get_file_info(filename)
      local open = open_doc_for(filename)
      if not info then
        view = diffview.string_to_string(old, "", "Index", "Deleted", true)
      elseif info.type ~= "file" or info.size > SIZE_LIMIT then
        core.warn("Git: cannot compare %s", entry.path)
        return
      elseif open and open:is_dirty() then
        -- A second editable copy would diverge from the unsaved document.
        local text = open:get_text(1, 1, math.huge, math.huge)
        title = name .. " (Unsaved)"
        view = diffview.string_to_string(old, text, "Index", "Editor", true)
      else
        view = diffview.string_to_file(old, filename, "Index", true)
        editable = true
      end
    end
    view.git = {
      repo = repo, path = entry.path, kind = kind, editable = editable,
      orig = kind == "staged" and entry.x == "R" and entry.orig or nil,
      version = repo.version,
    }
    connect_arrows(view)
    show(view, title, editable)
  end)
end

return diff
