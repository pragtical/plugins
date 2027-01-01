-- Change markers, status bar items and keeping open diffs current.
local core = require "core"
local config = require "core.config"
local style = require "core.style"
local Doc = require "core.doc"
local DocView = require "core.docview"
local git = require "plugins.git-lite.git"
local model = require "plugins.git-lite.model"
local diffs = require "plugins.git-lite.ui.diff"

local editor = {}

local SIZE_LIMIT = 2 * 1024 * 1024
local LINE_LIMIT = 20000

---@type table<core.doc, table>
local states = setmetatable({}, { __mode = "k" })

---Compare two lists of lines.
---@return table<integer, "added"|"modified"> lines Keyed by current line
---@return table<integer, boolean> deletions Lines removed before the key
function editor.compare(base, lines, yield)
  local marks, deletions = {}, {}
  local line, removed, count = 1, 0, 0
  local function flush()
    if removed > 0 then deletions[line] = true end
    removed = 0
  end
  for edit in diff.diff_iter(base, lines) do
    if edit.tag == "delete" then
      if edit.a then removed = removed + 1 end
    elseif edit.tag == "insert" then
      if edit.b then
        -- Removed lines followed by new ones are a modification.
        marks[line] = removed > 0 and "modified" or "added"
        removed = math.max(0, removed - 1)
        line = line + 1
      end
    else
      flush()
      if edit.b then
        if edit.tag == "modify" then
          marks[line] = edit.a and "modified" or "added"
        end
        line = line + 1
      elseif edit.a then
        removed = removed + 1
      end
    end
    count = count + 1
    if yield and count % 500 == 0 then yield() end
  end
  flush()
  return marks, deletions
end

local function split_lines(text)
  text = text:gsub("\r\n", "\n")
  if text:sub(-1) ~= "\n" then text = text .. "\n" end
  local lines = {}
  for line in text:gmatch("[^\n]*\n") do lines[#lines + 1] = line end
  return lines
end

local function update(doc)
  if not doc.abs_filename then return end
  local repo, path = model.find(doc.abs_filename)
  if not repo or not repo.loaded then
    doc.git_markers, states[doc] = nil, nil
    return
  end
  local state = states[doc] or {}
  states[doc] = state
  local edits = doc.git_edits or 0
  local reload = state.repo ~= repo or state.version ~= repo.version
    or state.path ~= path
  -- Reloading a document replaces its lines without counting as an edit.
  if not reload and state.edits == edits and state.lines == doc.lines then
    return
  end
  state.lines = doc.lines

  if reload then
    state.repo, state.version, state.path = repo, repo.version, path
    local content = git.read_blob(repo.root, "", path)
    state.base = content and #content <= SIZE_LIMIT
      and not content:find("\0", 1, true) and split_lines(content) or nil
  end
  state.edits = edits

  if not state.base or #state.base > LINE_LIMIT or #doc.lines > LINE_LIMIT then
    doc.git_markers = nil
  else
    local lines = {}
    for i, line in ipairs(doc.lines) do lines[i] = line end
    local marks, deletions = editor.compare(state.base, lines, coroutine.yield)
    doc.git_markers = { lines = marks, deletions = deletions }
  end
  core.redraw = true
end

local function draw_marker(view, markers, line, x, y)
  local kind = markers.lines[line]
  local width = math.max(2, math.floor(3 * SCALE))
  local height = view.get_line_visual_height
    and view:get_line_visual_height(line) or view:get_line_height()
  x = x + math.floor(style.padding.x / 4)
  if kind then
    local color = kind == "added" and style.good or style.warn
    renderer.draw_rect(x, y, width, height, color)
  end
  if markers.deletions[line] then
    renderer.draw_rect(x, y, width * 3, width, style.error)
  end
  if line == #view.doc.lines and markers.deletions[line + 1] then
    renderer.draw_rect(x, y + height - width, width * 3, width, style.error)
  end
end

local function status_items()
  local status_view = core.status_view
  if not status_view or status_view:get_item("git:branch") then return end

  status_view:add_item({
    name = "git:branch",
    alignment = status_view.Item.LEFT,
    command = "git:checkout",
    tooltip = "Switch branch",
    get_item = function()
      local repo = model.current
      if not repo or not repo.loaded then return {} end
      return { style.text, "git: " .. repo.branch }
    end,
  })

  status_view:add_item({
    name = "git:sync",
    alignment = status_view.Item.LEFT,
    command = "git:sync",
    tooltip = "Pull and push",
    get_item = function()
      local repo = model.current
      if not repo or not repo.loaded then return {} end
      if repo.busy then return { style.dim, repo.activity .. "…" } end
      if not repo.upstream then return { style.dim, "publish" } end
      return { style.text, "↓" .. repo.behind .. " ↑" .. repo.ahead }
    end,
  })
end

function editor.setup()
  local on_text_change = Doc.on_text_change
  function Doc:on_text_change(...)
    self.git_edits = (self.git_edits or 0) + 1
    return on_text_change(self, ...)
  end

  local draw_line_gutter = DocView.draw_line_gutter
  function DocView:draw_line_gutter(line, x, y, width)
    local height = draw_line_gutter(self, line, x, y, width)
    local markers = self.doc.git_markers
    if markers and config.plugins["git-lite"].gutter and not self.diff_view_parent then
      draw_marker(self, markers, line, x, y)
    end
    return height
  end

  status_items()

  core.add_thread(function()
    while true do
      if config.plugins["git-lite"].gutter then
        for _, doc in ipairs({ table.unpack(core.docs) }) do
          core.try(update, doc)
        end
      end
      for _, view in ipairs(core.root_view.root_node:get_children()) do
        if view.git and view.git.version ~= view.git.repo.version then
          core.try(diffs.reload, view)
        end
      end
      coroutine.yield(0.25)
    end
  end)
end

return editor
