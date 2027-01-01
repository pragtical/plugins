-- Resolving conflict markers in the editor.
local core = require "core"
local common = require "core.common"
local style = require "core.style"
local DocView = require "core.docview"
local model = require "plugins.git-lite.model"

local conflicts = {}

-- Themes have no color that is sure to differ from the current side.
local INCOMING = { common.color "#4a90d9" }

---@class plugins.git-lite.conflict
---@field first integer Line of `<<<<<<<`
---@field base? integer Line of `|||||||`, in the diff3 style
---@field middle integer Line of `=======`
---@field last integer Line of `>>>>>>>`

local function is_marker(line, marker)
  if line:sub(1, 7) ~= marker then return false end
  local after = line:sub(8, 8)
  return after == "" or after == " " or after == "\n" or after == "\r"
end

---@param lines string[]
---@return plugins.git-lite.conflict[]
function conflicts.parse(lines)
  local blocks, block = {}, nil
  for i, line in ipairs(lines) do
    if is_marker(line, "<<<<<<<") then
      block = { first = i }
    elseif block then
      if not block.middle and is_marker(line, "|||||||") then
        block.base = i
      elseif not block.middle and is_marker(line, "=======") then
        block.middle = i
      elseif block.middle and is_marker(line, ">>>>>>>") then
        block.last = i
        blocks[#blocks + 1] = block
        block = nil
      end
    end
  end
  return blocks
end

---Conflicts of a document, parsed again only after it changed.
---@param doc core.doc
---@return plugins.git-lite.conflict[]
function conflicts.of(doc)
  local cache = doc.git_conflicts
  if not cache or cache.lines ~= doc.lines or cache.edits ~= doc.git_edits then
    cache = {
      lines = doc.lines, edits = doc.git_edits,
      blocks = conflicts.parse(doc.lines),
    }
    doc.git_conflicts = cache
  end
  return cache.blocks
end

---Replace a conflict with the chosen sides.
---@param doc core.doc
---@param block plugins.git-lite.conflict
---@param choice "current"|"incoming"|"both"
function conflicts.accept(doc, block, choice)
  local kept = {}
  local function keep(first, last)
    for i = first, last do kept[#kept + 1] = doc.lines[i] end
  end
  if choice ~= "incoming" then
    keep(block.first + 1, (block.base or block.middle) - 1)
  end
  if choice ~= "current" then keep(block.middle + 1, block.last - 1) end
  local text = table.concat(kept)

  local first = block.first
  if block.last < #doc.lines then
    doc:remove(first, 1, block.last + 1, 1)
  else
    -- The final newline belongs to the document.
    text = text:gsub("\n$", "")
    if text == "" and first > 1 then
      doc:remove(first - 1, math.huge, block.last, math.huge)
    else
      doc:remove(first, 1, block.last, math.huge)
    end
  end
  if text ~= "" then doc:insert(first, 1, text) end
  doc:set_selection(math.min(first, #doc.lines), 1)
end

---Whether a view shows a document whose conflicts can be resolved.
local function resolvable(view)
  return view and view.extends and view:extends(DocView)
    and view.doc.abs_filename and not view.diff_view_parent
    and model.find(view.doc.abs_filename) ~= nil
end

---The conflict around the cursor of a view.
---@return plugins.git-lite.conflict?
function conflicts.at_cursor(view)
  if not resolvable(view) then return end
  local line = view.doc:get_selection()
  for _, block in ipairs(conflicts.of(view.doc)) do
    if line >= block.first and line <= block.last then return block end
  end
end

---@param view core.docview
---@param direction 1|-1
function conflicts.jump(view, direction)
  local blocks = conflicts.of(view.doc)
  if #blocks == 0 then return end
  local line = view.doc:get_selection()
  local target = direction > 0 and blocks[1] or blocks[#blocks]
  for i = direction > 0 and 1 or #blocks, direction > 0 and #blocks or 1,
    direction
  do
    if (blocks[i].first - line) * direction > 0 then
      target = blocks[i]
      break
    end
  end
  view.doc:set_selection(target.first, 1)
  view:scroll_to_line(target.first, true)
end

local CHOICES = {
  { "current", "Accept Current" },
  { "incoming", "Accept Incoming" },
  { "both", "Accept Both" },
}

---The actions drawn after the first line of a conflict.
local function buttons(view, block)
  local line = block.first
  local x, y = view:get_line_screen_position(line, #view.doc.lines[line])
  x = x + style.padding.x * 2
  local result = {}
  for _, choice in ipairs(CHOICES) do
    local w = style.font:get_width(choice[2]) + style.padding.x
    result[#result + 1] = {
      choice = choice[1], label = choice[2],
      x = x, y = y, w = w, h = view:get_line_height(),
    }
    x = x + w + style.padding.x / 2
  end
  return result
end

local function button_at(view, x, y)
  if not resolvable(view) then return end
  for _, block in ipairs(conflicts.of(view.doc)) do
    for _, button in ipairs(buttons(view, block)) do
      if x >= button.x and x < button.x + button.w
        and y >= button.y and y < button.y + button.h
      then
        return button, block
      end
    end
  end
end

local function tint(color)
  return { color[1], color[2], color[3], 65 }
end

function conflicts.setup()
  local draw_line_body = DocView.draw_line_body
  function DocView:draw_line_body(line, x, y)
    local blocks = not self.diff_view_parent and self.doc.abs_filename
      and conflicts.of(self.doc)
    local found
    for _, block in ipairs(blocks or {}) do
      if line >= block.first and line <= block.last then
        found = block
        break
      end
    end
    if not found or not resolvable(self) then
      return draw_line_body(self, line, x, y)
    end

    local height = draw_line_body(self, line, x, y)
    local color
    if line < (found.base or found.middle) then
      color = style.good
    elseif line > found.middle then
      color = INCOMING
    else
      color = style.dim
    end
    renderer.draw_rect(
      self.position.x, y, self.size.x, height or self:get_line_height(),
      tint(color)
    )
    if line == found.first then
      for _, button in ipairs(buttons(self, found)) do
        renderer.draw_rect(
          button.x, button.y, button.w, button.h, style.line_highlight
        )
        common.draw_text(
          style.font, style.accent, button.label, "center",
          button.x, button.y, button.w, button.h
        )
      end
    end
    return height
  end

  local on_mouse_pressed = DocView.on_mouse_pressed
  function DocView:on_mouse_pressed(button, x, y, clicks)
    if button == "left" then
      local hit, block = button_at(self, x, y)
      if hit then
        conflicts.accept(self.doc, block, hit.choice)
        return true
      end
    end
    return on_mouse_pressed(self, button, x, y, clicks)
  end

  local on_mouse_moved = DocView.on_mouse_moved
  function DocView:on_mouse_moved(x, y, ...)
    local result = on_mouse_moved(self, x, y, ...)
    if not self.mouse_selecting and button_at(self, x, y) then
      self.cursor = "hand"
    end
    return result
  end
end

return conflicts
