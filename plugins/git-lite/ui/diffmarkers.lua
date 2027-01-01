-- Makes the change marks of a diff follow the minimap.
--
-- Older releases of diffview paint them at whole file positions over whatever
-- the panes use as scrollbar, so on a minimap they stay put while it scrolls.
-- Newer ones use the scrollbar marker API and need no help.
local core = require "core"
local common = require "core.common"
local config = require "core.config"
local style = require "core.style"
local View = require "core.view"
local DocView = require "core.docview"

local diffmarkers = {}

local function change_color(tag)
  return tag == "insert" and style.diff_insert
    or tag == "delete" and style.diff_delete
    or tag == "modify" and style.diff_modify
end

---Call `fn` for every run of equally changed lines, with its aligned rows.
local function each_change(changes, side, fn)
  local line = 1
  while changes[line] do
    local tag, last = changes[line].tag, line
    while changes[last + 1] and changes[last + 1].tag == tag do
      last = last + 1
    end
    local color = change_color(tag)
    if color then
      local first_row = side.starts[line] or 0
      local end_row = (side.starts[last] or first_row) + (side.heights[last] or 1)
      fn(first_row, end_row, color)
    end
    line = last + 1
  end
end

---Where a scrollbar shows the whole file.
local function draw_overview(view, scrollbar, changes, side)
  local x, y, w, h = scrollbar:get_track_rect()
  local thumb_x, _, thumb_w = scrollbar:get_thumb_rect()
  if thumb_w > 0 then x, w = thumb_x, thumb_w end
  local scrollable = math.max(1, view:get_scrollable_size())
  local line_height = view.get_line_height and view:get_line_height()
    or view:get_aligned_layout().line_height
  each_change(changes, side, function(first, last, color)
    local from = common.clamp(
      (style.padding.y + first * line_height) / scrollable, 0, 1
    )
    local to = common.clamp(
      (style.padding.y + last * line_height) / scrollable, from, 1
    )
    renderer.draw_rect(
      x, y + from * h, w, math.max(2 * SCALE, (to - from) * h), color
    )
  end)
end

---Where the minimap currently shows those rows.
local function draw_on_minimap(minimap, changes, side)
  local x, y, w, h = minimap:get_track_rect()
  if w <= 0 or h <= 0 or not minimap.highlight_x then return end
  local first_shown, _, offset = minimap:get_minimap_lines()
  -- The minimap does not expose its row height.
  local spacing = math.max(
    1, math.floor(2 * SCALE * config.plugins.minimap.scale + 0.5)
  )
  core.push_clip_rect(x, y, w, h)
  each_change(changes, side, function(first, last, color)
    renderer.draw_rect(
      minimap.highlight_x, y - offset + (first + 1 - first_shown) * spacing,
      minimap.highlight_width, (last - first) * spacing, color
    )
  end)
  core.pop_clip_rect()
end

local function draw_thumb(scrollbar)
  local highlight = scrollbar.hovering.thumb or scrollbar.dragging
  local color = { table.unpack(highlight and style.scrollbar2 or style.scrollbar) }
  color[4] = 100
  local x, y, w, h = scrollbar:get_thumb_rect()
  renderer.draw_rect(x, y, w, h, color)
end

local function draw_scrollbar(self)
  View.draw_scrollbar(self)
  local layout = self:get_aligned_layout()
  for _, pane in ipairs({
    { self.doc_view_a, self.a_changes, layout.a },
    { self.doc_view_b, self.b_changes, layout.b },
  }) do
    local view, changes, side = table.unpack(pane)
    local scrollbar = view.v_scrollbar
    if scrollbar.is_minimap_enabled and scrollbar:is_minimap_enabled() then
      draw_on_minimap(scrollbar, changes, side)
    else
      draw_overview(view, scrollbar, changes, side)
    end
    draw_overview(self, self.v_scrollbar, changes, side)
  end
  draw_thumb(self.doc_view_a.v_scrollbar)
  draw_thumb(self.doc_view_b.v_scrollbar)
  draw_thumb(self.v_scrollbar)
end

---@param view plugins.diffview.view
function diffmarkers.apply(view)
  if DocView.draw_line_marker or not view.get_aligned_layout then return end
  view.draw_scrollbar = draw_scrollbar
end

return diffmarkers
