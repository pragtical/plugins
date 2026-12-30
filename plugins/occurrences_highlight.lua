-- mod-version:3
--------------------------------------------------------------------------------
-- Plugin: Occurrences Highlight & Scrollbar Markers
-- Description: VS Code-style occurrences highlight and scrollbar track indicators
--------------------------------------------------------------------------------

local core = require "core"
local config = require "core.config"
local command = require "core.command"
local common = require "core.common"
local DocView = require "core.docview"

-- Safe Plugin Configurations

config.plugins.occurrences = common.merge({
  enabled = true,
  highlight_word_under_caret = nil,
  match_whole_word = nil,
  case_sensitive = true,
  min_length = 2,
  show_scrollbar_markers = true, 
  colour = { 80, 160, 240, 70 }, -- Text highlight colour (RGBA translucent blue) 
  marker_colour = { 255, 170, 40, 230 }, -- Scrollbar marker colour (RGBA bright amber/orange, VS Code style) 
  config_spec = {
    name = "Occurrences Highlight",
    {
      label = "Enabled",
      description = "Activate cccurrences-highlight by default.",
      path = "enabled",
      type = "toggle",
      default = true
    },
    {
      label = "Highlight Word Under Caret",
      description = "Enable to highlight word under caret",
      path = "highlight_word_under_caret",
      type = "toggle",
      default = false
    },
    {
      label = "Match Whole Word",
      description = "Enable to match whole word",
      path = "match_whole_word",
      type = "toggle",
      default = false
    },
    {
      label = "Case Sensitive",
      description = "Enable case sensitivity",
      path = "case_sensitive",
      type = "toggle",
      default = true
    },
    {
      label = "Minimum Length",
      description = "The minimum required length of symbols applicable for highlighting.",
      path = "min_length",
      type = "number",
      default = 2,
      min = 1
    },
    {
      label = "Show Scrollbar Markers",
      description = "Draw matching symbol markers on the scrollbar.",
      path = "show_scrollbar_markers",
      type = "toggle",
      default = true
    },
    {
      label = "Colour",
      description = "The color of highlighted symbols.",
      path = "colour",
      type = "color",
      default = string.format("#%02X%02X%02X%02X",
        80, 160, 240, 70
      )
    },
    {
      label = "Marker Colour",
      description = "The color of markers on the scrollbar.",
      path = "marker_colour",
      type = "color",
      default = string.format("#%02X%02X%02X%02X",
        255, 170, 40, 230
      )
    },
  }
}, config.plugins.occurrences)

local opts = config.plugins.occurrences


-- Extract word under caret
local function get_word_at_caret(doc, line, col)
  local line_text = doc.lines[line]
  if not line_text then return nil end

  if col > #line_text or not line_text:sub(col, col):match("[%w_]") then
    if col > 1 and line_text:sub(col - 1, col - 1):match("[%w_]") then
      col = col - 1
    else
      return nil
    end
  end

  local s = col
  while s > 1 and line_text:sub(s - 1, s - 1):match("[%w_]") do
    s = s - 1
  end

  local e = col
  while e <= #line_text and line_text:sub(e, e):match("[%w_]") do
    e = e + 1
  end

  if s < e then
    return line_text:sub(s, e - 1)
  end
  return nil
end

-- Determine target word or selection
local function get_target_string(doc)
  local line1, col1, line2, col2 = doc:get_selection()
  if line1 > line2 or (line1 == line2 and col1 > col2) then
    line1, col1, line2, col2 = line2, col2, line1, col1
  end

  local is_selection = (line1 ~= line2) or (col1 ~= col2)

  if is_selection then
    if line1 == line2 then
      local line_text = doc.lines[line1]
      if line_text then
        return line_text:sub(col1, col2 - 1)
      end
    end
  elseif opts.highlight_word_under_caret then
    return get_word_at_caret(doc, line1, col1)
  end

  return nil
end

local function find_match(text, needle, pos)
  while true do
    local s, e = text:find(needle, pos, true)
    if not s then return end
    if not opts.match_whole_word or (
      not text:sub(s - 1, s - 1):match("[%w_]")
      and not text:sub(e + 1, e + 1):match("[%w_]")
    ) then
      return s, e
    end
    pos = s + 1
  end
end

-- Markers only need the first occurrence on each line. A single long
-- line can contain millions of matches, so locate individual hits on draw.
local function search_occurrences(doc, target)
  if not target or #target < opts.min_length then return nil end
  if not target:match("[%w_]") then return nil end
  local needle = opts.case_sensitive and target or target:lower()
  local results, lines = {}, {}
  for i, text in ipairs(doc.lines) do
    if find_match(opts.case_sensitive and text or text:lower(), needle, 1) then
      results[i] = true
      lines[#lines + 1] = i
    end
  end
  return results, lines, needle
end

-- Share the search between text highlights and scrollbar markers.
local function get_occurrences_cached(dv)
  if not opts.enabled or not dv.doc then return nil end

  local doc = dv.doc
  local line1, col1, line2, col2 = doc:get_selection()
  local change_id = doc.get_change_id and doc:get_change_id() or #doc.lines

  if dv.occurrences_cache
     and dv.occurrences_cache.doc == doc
     and dv.occurrences_cache.whole == opts.match_whole_word
     and dv.occurrences_cache.sensitive == opts.case_sensitive
     and dv.occurrences_cache.change_id == change_id
     and dv.occurrences_cache.line1 == line1
     and dv.occurrences_cache.col1 == col1
     and dv.occurrences_cache.line2 == line2
     and dv.occurrences_cache.col2 == col2 then
    return dv.occurrences_cache.results, dv.occurrences_cache
  end

  local target = get_target_string(doc)
  local results, lines, needle = search_occurrences(doc, target)

  dv.occurrences_cache = {
    doc = doc,
    change_id = change_id,
    line1 = line1,
    col1 = col1,
    line2 = line2,
    col2 = col2,
    results = results,
    needle = needle,
    whole = opts.match_whole_word,
    sensitive = opts.case_sensitive,
    lines = lines
  }

  return results, dv.occurrences_cache
end

-- 1. Draw text inline highlights
local draw_line_body = DocView.draw_line_body

function DocView:draw_line_body(line, x, y)
  local height = draw_line_body(self, line, x, y)
  core.try(function()
    local matches, cache = get_occurrences_cached(self)
    if not matches or not matches[line] then return end
    local text, needle = self.doc.lines[line], cache.needle
    local first, last = 1, #text
    if #text > 512 and self.get_visible_cols_range then
      first, last = self:get_visible_cols_range(line)
      if first == 0 then return end
    end
    -- Include hits crossing either edge and their word boundaries.
    local offset = math.max(0, first - #needle - 1)
    text = text:sub(offset + 1, last + #needle)
    if not opts.case_sensitive then text = text:lower() end
    local pos, lh = math.max(1, first - #needle + 1 - offset), self:get_line_height()
    while true do
      local s, e = find_match(text, needle, pos)
      if not s or s + offset > last then break end
      local col, stop = math.max(first, s + offset), math.min(last, e + offset) + 1
      while col < stop do
        local after = stop
        if self.visual_row_from_position then
          local row = self:visual_row_from_position(line, col)
          local next_line, next_col = self:visual_position_from_row(row + 1)
          if next_line == line and next_col > col then after = math.min(after, next_col) end
        end
        local x1, y1 = self:get_line_screen_position(line, col)
        local x2 = x + self:get_col_x_offset(line, after, true)
        if x2 > x1 then renderer.draw_rect(x1, y1, x2 - x1, lh, opts.colour) end
        col = after
      end
      pos = s + 1
    end
  end)
  return height
end

-- 2. Draw matching lines on the scrollbar or minimap.
-- Cache runs of matches that touch on this track. Only uniform-height
-- documents can safely combine lines with gaps smaller than a pixel.
local function marker_ranges(view, scrollbar, cache)
  local step = 1
  if scrollbar.marker_scale and view:get_visual_lines().identity
    and not view.diff_view_parent then
    step = math.max(1, math.floor(1 / (scrollbar.marker_scale * view:get_line_height())))
  end
  if step ~= cache.step then
    local ranges = {}
    for _, line in ipairs(cache.lines) do
      if #ranges > 0 and line - ranges[#ranges] <= step then
        ranges[#ranges] = line
      else
        ranges[#ranges + 1], ranges[#ranges + 2] = line, line
      end
    end
    cache.step, cache.ranges = step, ranges
  end
  return cache.ranges
end

if DocView.draw_line_marker then
  local draw_markers = DocView.draw_scrollbar_markers
  function DocView:draw_scrollbar_markers(scrollbar)
    if scrollbar.direction == "v" and opts.enabled and opts.show_scrollbar_markers then
      local results, cache = get_occurrences_cached(self)
      if results then
        local ranges = marker_ranges(self, scrollbar, cache)
        local first = scrollbar.marker_first_line or 1
        local last = scrollbar.marker_last_line or #self.doc.lines
        for i = 1, #ranges, 2 do
          if ranges[i] > last then break end
          if ranges[i + 1] >= first then
            self:draw_line_marker(scrollbar, ranges[i], opts.marker_colour, ranges[i + 1])
          end
        end
      end
    end
    draw_markers(self, scrollbar)
  end
else
  -- Backward compatibility with Pragtical before the scrollbar marker API.
  -- Remove this branch once all supported versions have DocView:draw_line_marker().
  local style = require "core.style"
  local draw_scrollbar = DocView.draw_scrollbar
  function DocView:draw_scrollbar()
    draw_scrollbar(self)
    if not opts.enabled or not opts.show_scrollbar_markers then return end
    local results, cache = get_occurrences_cached(self)
    if not results then return end

    local lh = self:get_line_height()
    local total = self:get_scrollable_size()
    if total <= 0 then total = #self.doc.lines * lh end
    local width, height = style.scrollbar_size, 3
    local x = self.position.x + self.size.x - width
    for _, line in ipairs(cache.lines) do
      local ratio = (line - 1) * lh / total
      local y = self.position.y + math.floor(ratio * (self.size.y - height))
      renderer.draw_rect(x, y, width, height, opts.marker_colour)
    end
  end
end

-- Register command palette options
command.add("core.docview", {
  ["occurrences:toggle"] = function()
    opts.enabled = not opts.enabled
  end,
  ["occurrences:toggle-markers"] = function()
    opts.show_scrollbar_markers = not opts.show_scrollbar_markers
  end
})

-- core.log("[Occurrences] Plugin with Scrollbar Markers loaded successfully.")
