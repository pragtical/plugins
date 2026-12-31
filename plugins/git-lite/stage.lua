-- Staging, unstaging and reverting individual lines.
--
-- The new content is composed from the rows of a line comparison and written
-- straight to the index, the work tree is not involved.
local core = require "core"
local DocView = require "core.docview"
local git = require "plugins.git-lite.git"
local model = require "plugins.git-lite.model"

local stage = {}

local BOM = "\239\187\191"
local SIZE_LIMIT = 2 * 1024 * 1024

---@class plugins.git-lite.row
---@field a? integer Line in the old version
---@field b? integer Line in the new version
---@field changed boolean
---@field hunk? integer Number of the run of changed rows

---@class plugins.git-lite.range
---@field first integer
---@field last integer
---@field caret? boolean Select every change around `first`

---@param a string[] Lines without terminators
---@param b string[]
---@return plugins.git-lite.row[]
function stage.rows(a, b)
  local function terminated(lines)
    local result = {}
    for i, line in ipairs(lines) do result[i] = line .. "\n" end
    return result
  end
  local rows = {}
  local ai, bi, hunk, inside = 1, 1, 0, false
  for edit in diff.diff_iter(terminated(a), terminated(b)) do
    local row = { changed = edit.tag ~= "equal" }
    if edit.a then row.a, ai = ai, ai + 1 end
    if edit.b then row.b, bi = bi, bi + 1 end
    if row.changed then
      if not inside then hunk, inside = hunk + 1, true end
      row.hunk = hunk
    else
      inside = false
    end
    rows[#rows + 1] = row
  end
  return rows
end

---Find the changed rows covered by line ranges of one side.
---@param rows plugins.git-lite.row[]
---@param side "a"|"b"
---@param ranges plugins.git-lite.range[]
---@return table<plugins.git-lite.row, boolean>
function stage.select(rows, side, ranges)
  -- Rows missing on this side sit before its next line.
  local position, next_line = {}, 1
  for _, row in ipairs(rows) do
    position[row] = row[side] or next_line
    if row[side] then next_line = row[side] + 1 end
  end
  local count = next_line - 1

  local selected = {}
  for _, range in ipairs(ranges) do
    local hunks = {}
    for _, row in ipairs(rows) do
      if row.changed then
        local line = position[row]
        if range.caret then
          -- Changes past the last line belong to it.
          if math.min(line, math.max(count, 1)) == range.first then
            hunks[row.hunk] = true
          end
        elseif row[side] then
          if line >= range.first and line <= range.last then
            selected[row] = true
          end
        elseif line > range.first and line <= range.last then
          selected[row] = true
        end
      end
    end
    for _, row in ipairs(rows) do
      if row.hunk and hunks[row.hunk] then selected[row] = true end
    end
  end
  return selected
end

---Join the old and new lines, taking the new version of the chosen rows.
---@param rows plugins.git-lite.row[]
---@param old string[] Lines with their terminators
---@param new string[]
---@param eol string
---@param take fun(row: plugins.git-lite.row): boolean
---@return string
function stage.compose(rows, old, new, eol, take)
  local pieces = {}
  for _, row in ipairs(rows) do
    local line
    if row.changed and take(row) then
      line = row.b and new[row.b]
    else
      line = row.a and old[row.a]
    end
    if line then
      local previous = pieces[#pieces]
      if previous and previous:sub(-1) ~= "\n" then
        pieces[#pieces] = previous .. eol
      end
      pieces[#pieces + 1] = line
    end
  end
  return table.concat(pieces)
end

local function split(text)
  local lines = {}
  for line in text:gmatch("[^\n]*\n?") do
    if line ~= "" then lines[#lines + 1] = line end
  end
  return lines
end

local function strip(lines)
  local result = {}
  for i, line in ipairs(lines) do
    line = line:gsub("\r?\n$", "")
    if i == 1 and line:sub(1, 3) == BOM then line = line:sub(4) end
    result[i] = line
  end
  return result
end

---A version as documents show it.
local function shown(lines)
  return table.concat(strip(lines), "\n")
end

local function validate(content, path)
  if #content > SIZE_LIMIT then return false, path .. " is too large" end
  if content:find("\0", 1, true) then return false, path .. " is binary" end
  if content:find("^version https://git%-lfs") then
    return false, path .. " is stored with Git LFS, stage the whole file"
  end
  return true
end

local function first_line(root, args)
  local ok, out = git.run(root, args)
  if ok then return out:match("^[^%z\r\n]+") end
end

---Content and mode of a path in the index or the last commit.
---@return string? content
---@return string? mode
local function read(root, revision, path)
  local entry = revision == ""
    and first_line(root, { "ls-files", "-s", "-z", "--", path })
    or first_line(root, { "ls-tree", "-z", "HEAD", "--", path })
  if not entry then return end
  return git.read_blob(root, revision, path), entry:match("^%d+")
end

---Lines of a document, matching the final newline of its file.
local function document_lines(doc, filename, eol)
  local info = filename and system.get_file_info(filename)
  local dirty = doc:is_dirty()
  if filename and not dirty and (not info or info.size == 0) then return {} end
  local lines = {}
  for i, line in ipairs(doc.lines) do
    lines[i] = line:gsub("\n$", "") .. eol
  end
  if filename and not dirty then
    local file = io.open(filename, "rb")
    if file then
      file:seek("end", -1)
      if file:read(1) ~= "\n" then
        lines[#lines] = lines[#lines]:sub(1, -#eol - 1)
      end
      file:close()
    end
  end
  if doc.bom and lines[1] then lines[1] = BOM .. lines[1] end
  return lines
end

local function write_index(root, path, content, mode)
  local args = { "hash-object", "-w", "--stdin" }
  -- Filters would rewrite a file that was committed with CRLF endings.
  args[#args + 1] = content:find("\r\n", 1, true) and "--no-filters"
    or "--path=" .. path
  local ok, out, err = git.run(root, args, content)
  if not ok then return false, err end
  local hash = out:match("^%x+")
  ok, out, err = git.run(root, {
    "update-index", "--add", "--cacheinfo", mode .. "," .. hash .. "," .. path
  })
  return ok, err
end

---@class plugins.git-lite.target
---@field repo plugins.git-lite.repo
---@field path string
---@field orig? string Path in the last commit, when renamed
---@field kind "staged"|"changes"
---@field doc core.doc Document holding the new version, or the old one when `side` is "a"
---@field side "a"|"b" Side the ranges refer to
---@field ranges plugins.git-lite.range[]
---@field old_doc? core.doc Old version on screen
---@field new_doc? core.doc New version on screen

---@param action "stage"|"unstage"|"revert"
---@param target plugins.git-lite.target
---@return boolean ok
---@return string? errmsg
function stage.apply(action, target)
  local root, path = target.repo.root, target.path
  local filename = target.repo:absolute(path)
  local index, mode = read(root, "", path)
  local old, new, old_text, new_text

  if action == "unstage" then
    local head, head_mode = read(root, "HEAD", target.orig or path)
    old_text, new_text = head or "", index or ""
    mode = mode or head_mode
    old, new = split(old_text), split(new_text)
  else
    if not index then
      if git.run(root, { "check-ignore", "-q", "--", path }) then
        return false, path .. " is ignored"
      end
    end
    old_text = index or ""
    old = split(old_text)
  end

  mode = mode or "100644"
  if mode ~= "100644" and mode ~= "100755" then
    return false, path .. " is not a regular file"
  end
  local eol = old_text:find("\r\n", 1, true) and "\r\n" or "\n"

  if action ~= "unstage" then
    local doc = target.new_doc or target.doc
    local encoding = doc.encoding
    if encoding and encoding ~= "UTF-8" and encoding ~= "ASCII" then
      return false, "partial staging needs a UTF-8 file"
    end
    -- Without a file behind it, the document is a copy of what is on screen.
    local source = doc.abs_filename == filename and filename or nil
    if not source and not system.get_file_info(filename) then
      new = {}
    else
      new = document_lines(doc, source, eol)
    end
    new_text = table.concat(new)
  end

  local ok, err = validate(old_text, path)
  if not ok then return false, err end
  ok, err = validate(new_text, path)
  if not ok then return false, err end

  local function stale(doc, lines)
    return doc and doc:get_text(1, 1, math.huge, math.huge) ~= shown(lines)
  end
  if stale(target.old_doc, old)
    or action == "unstage" and stale(target.new_doc, new)
  then
    target.repo.version = target.repo.version + 1
    return false, "the diff was out of date, it has been reloaded"
  end

  local rows = stage.rows(strip(old), strip(new))
  local selected = stage.select(rows, target.side, target.ranges)
  if not next(selected) then return false, "there is no change at the selection" end
  local function take(row)
    -- Staging takes the chosen rows, the other actions keep all the rest.
    if action == "stage" then return selected[row] == true end
    return not selected[row]
  end
  local content = stage.compose(rows, old, new, eol, take)

  if action == "revert" then
    local doc = target.new_doc or target.doc
    local line, col = doc:get_selection()
    local text = content:gsub("\r\n", "\n"):gsub("\n$", "")
    if text:sub(1, 3) == BOM then text = text:sub(4) end
    doc:remove(1, 1, math.huge, math.huge)
    doc:insert(1, 1, text)
    doc:set_selection(line, col)
    return true
  end

  if content == "" and action == "stage" and not system.get_file_info(filename) then
    return git.stage(root, { { path = path } })
  end
  if content == "" and action == "unstage" and not read(root, "HEAD", path) then
    return git.unstage(root, { { path = path, x = "A" } })
  end
  return write_index(root, path, content, mode)
end

---What the line actions would operate on in a view.
---@return plugins.git-lite.target?
function stage.target(view)
  if not (view and view.extends and view:extends(DocView)) then return end
  local doc = view.doc
  local ranges = {}
  for _, line1, col1, line2, col2 in doc:get_selections(true) do
    if line1 == line2 and col1 == col2 then
      ranges[#ranges + 1] = { first = line1, last = line1, caret = true }
    else
      -- A selection ending at the start of a line does not include it.
      if col2 == 1 and line2 > line1 then line2 = line2 - 1 end
      ranges[#ranges + 1] = { first = line1, last = line2 }
    end
  end

  local parent = view.diff_view_parent
  if parent then
    local info = parent.git
    if not info then return end
    return {
      repo = info.repo, path = info.path, orig = info.orig, kind = info.kind,
      doc = doc, ranges = ranges, editable = info.editable,
      side = view == parent.doc_view_a and "a" or "b",
      old_doc = parent.doc_view_a.doc, new_doc = parent.doc_view_b.doc,
    }
  end

  if not doc.abs_filename then return end
  local repo, path = model.find(doc.abs_filename)
  if not repo then return end
  return {
    repo = repo, path = path, kind = "changes", doc = doc, side = "b",
    ranges = ranges, editable = true,
  }
end

---Whether an action makes sense for a target.
---@param action "stage"|"unstage"|"revert"
---@param target? plugins.git-lite.target
function stage.allows(action, target)
  if not target then return false end
  if action == "unstage" then return target.kind == "staged" end
  if target.kind ~= "changes" then return false end
  return action == "stage" or target.editable == true
end

---@param action "stage"|"unstage"|"revert"
---@param target plugins.git-lite.target
function stage.run(action, target)
  for _, entry in ipairs(target.repo.conflicts) do
    if entry.path == target.path then
      core.warn("Git: resolve the merge conflict first")
      return
    end
  end
  target.repo:operate(action .. " lines", function()
    return stage.apply(action, target)
  end)
end

return stage
