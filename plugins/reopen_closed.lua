-- mod-version:3
local core = require "core"
local command = require "core.command"
local keymap = require "core.keymap"
local DocView = require "core.docview"
local RootView = require "core.rootview"

local storage_file = USERDIR .. PATHSEP .. "reopen_closed_history.lua"

-- project path -> closed files, most recently closed last
local histories = {}
-- files open at the previous scan, and the project they were open in
local open_docs, open_project = {}, nil

local function current_project()
  if core.root_project then
    local project = core.root_project()
    return project and project.path
  end
  return core.project_dir
end

local function read_storage()
  local ok, data = pcall(dofile, storage_file)
  return ok and type(data) == "table" and data or {}
end

local function get_history(project)
  if not histories[project] then
    histories[project] = read_storage()[project] or {}
  end
  return histories[project]
end

local function save_history(project)
  -- read again so that other instances' projects are not overwritten
  local data = read_storage()
  data[project] = histories[project]

  local fp, err = io.open(storage_file, "w")
  if not fp then
    core.error("Unable to save closed files history: %s", err)
    return
  end
  fp:write("return {\n")
  for name, files in pairs(data) do
    if #files > 0 then
      fp:write(string.format("[%q] = {\n", name))
      for _, file in ipairs(files) do
        fp:write(string.format("%q,\n", file))
      end
      fp:write("},\n")
    end
  end
  fp:write("}\n")
  fp:close()
end

local function remove_file(history, filename)
  for i = #history, 1, -1 do
    if history[i] == filename then
      table.remove(history, i)
      return true
    end
  end
  return false
end

-- Returns the open docs that have a file, in tab order, and a set of them
local function get_open_docs()
  local docs, set = {}, {}
  for _, view in ipairs(core.root_view.root_node:get_children()) do
    local doc = view:is(DocView) and view.doc
    if doc and doc.abs_filename and not set[doc] then
      set[doc] = true
      table.insert(docs, doc)
    end
  end
  return docs, set
end

-- Comparing what is open catches every way of closing a file: closing a tab,
-- closing all of them, switching project, etc.
local function scan()
  local project = current_project()
  if not project then return end
  local docs, set = get_open_docs()
  local changed = {}

  -- files closed since the last scan belong to the project they were open in
  for _, doc in ipairs(open_docs) do
    if not set[doc] then
      local history = get_history(open_project)
      remove_file(history, doc.abs_filename)
      table.insert(history, doc.abs_filename)
      changed[open_project] = true
    end
  end

  -- a file that was opened again is no longer closed
  local previous = {}
  for _, doc in ipairs(open_docs) do previous[doc] = true end
  for _, doc in ipairs(docs) do
    if not previous[doc] or project ~= open_project then
      if remove_file(get_history(project), doc.abs_filename) then
        changed[project] = true
      end
    end
  end

  open_docs, open_project = docs, project
  for name in pairs(changed) do
    save_history(name)
  end
end

local update = RootView.update
function RootView:update(...)
  update(self, ...)
  scan()
end

local function reopen_last_closed_file()
  scan()
  local project = current_project()
  local history = get_history(project)
  for i = #history, 1, -1 do
    local filename = history[i]
    -- missing files are kept, as they may come back (e.g. on a branch switch)
    local info = system.get_file_info(filename)
    if info and info.type == "file" then
      table.remove(history, i)
      save_history(project)
      core.root_view:open_doc(core.open_doc(filename))
      scan()
      return
    end
  end
  core.log("No closed file to reopen")
end

command.add(nil, {
  ["reopen-closed:reopen-last-closed-file"] = reopen_last_closed_file
})

keymap.add {
  [PLATFORM == "Mac OS X" and "cmd+shift+t" or "ctrl+shift+t"] = "reopen-closed:reopen-last-closed-file"
}
