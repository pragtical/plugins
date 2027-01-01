-- mod-version:3.11
local core = require "core"
local command = require "core.command"
local common = require "core.common"
local config = require "core.config"
local style = require "core.style"
local Doc = require "core.doc"
local DocView = require "core.docview"
local Highlighter = require "core.doc.highlighter"
local Scrollbar = require "core.scrollbar"

-- Sample configurations:
-- full width:
-- config.plugins.minimap.highlight_width = 100
-- config.plugins.minimap.gutter_width = 0
-- left side:
-- config.plugins.minimap.highlight_align = 'left'
-- config.plugins.minimap.highlight_width = 3
-- config.plugins.minimap.gutter_width = 4
-- right side:
-- config.plugins.minimap.highlight_align = 'right'
-- config.plugins.minimap.highlight_width = 5
-- config.plugins.minimap.gutter_width = 0

-- General plugin settings
config.plugins.minimap = common.merge({
  enabled = true,
  width = 100,
  status = "expanded",
  instant_scroll = false,
  syntax_highlight = true,
  scale = 1,
  -- number of spaces needed to split a token
  spaces_to_split = 2,
  -- file extensions to disable minimap
  exclude = {},
  -- hide on small docs (can be true, false or min number of lines)
  avoid_small_docs = false,
  -- how many spaces one tab is equivalent to
  tab_width = 4,
  draw_background = true,
  -- you can override these colors
  selection_color = nil,
  caret_color = nil,
  -- If other plugins provide per-line highlights,
  -- this controls the placement. (e.g. gitdiff_highlight)
  highlight_align = 'left',
  highlight_width = 3,
  gutter_width = 5,
  -- The config specification used by the settings gui
  config_spec = {
    name = "Mini Map",
    {
      label = "Enabled",
      description = "Activate the minimap by default.",
      path = "enabled",
      type = "toggle",
      default = true
    },
    {
      label = "Width",
      description = "Width of the minimap in pixels.",
      path = "width",
      type = "number",
      default = 100,
      min = 50,
      max = 1000
    },
    {
      label = "Status",
      description = "Default state for the minimap.",
      path = "status",
      type = "selection",
      default = "expanded",
      values = {
        {"Auto", "auto"},
        {"Expanded", "expanded"}
      }
    },
    {
      label = "Instant Scroll",
      description = "When enabled disables the scrolling animation.",
      path = "instant_scroll",
      type = "toggle",
      default = false
    },
    {
      label = "Syntax Highlighting",
      description = "Disable to improve performance.",
      path = "syntax_highlight",
      type = "toggle",
      default = true
    },
    {
      label = "Scale",
      description = "Size of the minimap using a scaling factor.",
      path = "scale",
      type = "number",
      default = 1,
      min = 0.5,
      max = 10,
      step = 0.1
    },
    {
      label = "Spaces to split",
      description = "Number of spaces needed to split a token.",
      path = "spaces_to_split",
      type = "number",
      default = 2,
      min = 1
    },
    {
      label = "Hide for small Docs",
      description = "Hide the minimap when a Doc is small enough.",
      path = "avoid_small_docs",
      type = "toggle",
      default = false
    },
    {
      label = "Exclude",
      description = "File extensions to disable the minimap.",
      path = "exclude",
      type = "LIST_STRINGS",
      default = {}
    },
    {
      label = "Small Docs definition",
      description = "Size of a Doc to be considered small. Use 0 to automatically decide.",
      path = "avoid_small_docs_len",
      type = "number",
      default = 0,
      min = 0,
      on_apply = function(value)
        if value == 0 then
          config.plugins.minimap.avoid_small_docs = true
        else
          config.plugins.minimap.avoid_small_docs = value
        end
      end
    },
    {
      label = "Tabs Width",
      description = "The amount of spaces that represent a tab.",
      path = "tab_width",
      type = "number",
      default = 4,
      min = 1,
      max = 8
    },
    {
      label = "Draw Background",
      description = "When disabled makes the minimap transparent.",
      path = "draw_background",
      type = "toggle",
      default = true
    },
    {
      label = "Selection Color",
      description = "Background color of selected text.",
      path = "selection_color",
      type = "color",
      get_value = function(value) return value or style.selection end
    },
    {
      label = "Caret Color",
      description = "Background color of active line.",
      path = "caret_color",
      type = "color",
      get_value = function(value) return value or style.caret end
    },
    {
      label = "Highlight Alignment",
      path = "highlight_align",
      type = "selection",
      default = "left",
      values = {
        {"Left", "left"},
        {"Right", "right"}
      }
    },
    {
      label = "Highlight Width",
      path = "highlight_width",
      type = "number",
      default = 3,
      min = 0,
      max = 50
    },
    {
      label = "Gutter Width",
      description = "Left padding of the minimap.",
      path = "gutter_width",
      type = "number",
      default = 5,
      min = 0,
      max = 50
    },
  }
}, config.plugins.minimap)


-- contains the settings values that require a cache reset if changed
local cached_settings = {
  color_scheme_canary = nil,
  syntax_highlight = nil,
  spaces_to_split = nil,
  scale = nil,
  width = nil,
}

-- Configure size for rendering each char in the minimap
local char_spacing
local char_height
local line_spacing

-- cache for the location of the rects for each Doc
local highlighter_cache
local function reset_cache()
  highlighter_cache = setmetatable({}, { __mode = "k" })
  cached_settings = {
    color_scheme_canary = style.syntax["normal"],
    syntax_highlight = config.plugins.minimap.syntax_highlight,
    spaces_to_split = config.plugins.minimap.spaces_to_split,
    scale = config.plugins.minimap.scale,
    width = config.plugins.minimap.width,
  }
  char_spacing = 0.8 * SCALE * config.plugins.minimap.scale
  -- keep y aligned to pixels
  char_height = math.max(1, math.floor(1 * SCALE * config.plugins.minimap.scale + 0.5))
  line_spacing = math.max(1, math.floor(2 * SCALE * config.plugins.minimap.scale + 0.5))
end
reset_cache()


local function reset_cache_if_needed()
  if
    cached_settings.color_scheme_canary ~= style.syntax["normal"]
    or cached_settings.syntax_highlight ~= config.plugins.minimap.syntax_highlight
    or cached_settings.spaces_to_split  ~= config.plugins.minimap.spaces_to_split
    or cached_settings.scale            ~= config.plugins.minimap.scale
    or cached_settings.width            ~= config.plugins.minimap.width
  then
    reset_cache()
  end
end


-- Move cache to make space for new lines
local prev_insert_notify = Highlighter.insert_notify
function Highlighter:insert_notify(line, n, ...)
  prev_insert_notify(self, line, n, ...)
  if not highlighter_cache[self] then
    highlighter_cache[self] = {}
  else
    local blanks = { }
    for i = 1, n do
      blanks[i] = false
    end
    common.splice(highlighter_cache[self], line, 0, blanks)
  end
end


-- Close the cache gap created by removed lines
local prev_remove_notify = Highlighter.remove_notify
function Highlighter:remove_notify(line, n, ...)
  prev_remove_notify(self, line, n, ...)
  if not highlighter_cache[self] then
    highlighter_cache[self] = {}
  else
    common.splice(highlighter_cache[self], line, n)
  end
end


-- Remove changed lines from the cache
local prev_tokenize_line = Highlighter.tokenize_line
function Highlighter:tokenize_line(idx, state, ...)
  local res = prev_tokenize_line(self, idx, state, ...)
  if not highlighter_cache[self] then
    highlighter_cache[self] = {}
  end
  highlighter_cache[self][idx] = false
  return res
end

-- Ask the Highlighter to retokenize the lines we have in cache
local prev_invalidate = Highlighter.invalidate
function Highlighter:invalidate(idx, ...)
  local cache = highlighter_cache[self]
  if cache then
    self.max_wanted_line = math.max(self.max_wanted_line, #cache)
  end
  return prev_invalidate(self, idx, ...)
end


-- Remove cache on Highlighter reset (for example on syntax change)
local prev_soft_reset = Highlighter.soft_reset
function Highlighter:soft_reset(...)
  prev_soft_reset(self, ...)
  highlighter_cache[self] = {}
end


local MiniMap = Scrollbar:extend()


function MiniMap:new(dv, original_v_scrollbar)
  MiniMap.super.new(self, { direction = "v", alignment = "e",
                            force_status = "expanded",
                            expanded_size = cached_settings.width,
                            expanded_margin = 0 })
  self.original_force_status = original_v_scrollbar.force_status
  self.original_expanded_size = original_v_scrollbar.expanded_size
  self.original_expanded_margin = original_v_scrollbar.expanded_margin
  self.original_minimum_thumb_size = original_v_scrollbar.minimum_thumb_size
  self.dv = dv
  self.enabled = nil
  self.was_enabled = true
end


function MiniMap:swap_to_status()
  local enabled = self:is_minimap_enabled()
  local status = config.plugins.minimap.status
  if enabled and (status == "expanded" or not self.was_enabled) then
    self.force_status = "expanded"
    self.expanded_size = cached_settings.width
    self.expanded_margin = 0
    self.was_enabled = true
  elseif not enabled and self.was_enabled then
    self.force_status = self.original_force_status
    self.expanded_size = self.original_expanded_size
    self.expanded_margin = self.original_expanded_margin
    self.minimum_thumb_size = self.original_minimum_thumb_size
    self.was_enabled = false
  end
end


function MiniMap:update()
  self:swap_to_status()
  if self:is_minimap_enabled() then
    reset_cache_if_needed()
    self.expanded_size = cached_settings.width
    local lh = self.dv:get_line_height()
    local nlines = self.dv.size.y / lh
    self.minimum_thumb_size = nlines * line_spacing
  end
  MiniMap.super.update(self)
end


-- Backward compatibility with plugins such as gitdiff_highlight. Remove
-- this hook and its call in draw() once they use the scrollbar marker API.
local function no_highlight() end
MiniMap.line_highlight_color = no_highlight


function MiniMap:is_minimap_enabled()
  local opts = config.plugins.minimap

  -- always disable regardless of self.enabled/config.plugins.minimap.enabled
  local doc = self.dv.doc
  local filename = doc and doc.filename
  local ext = type(filename) == "string" and filename:match("%.([^%.]+)$")
  if opts.exclude and ext then
    local ext_lower = ext:lower()
    local exclude_exts = type(opts.exclude) == "table" and opts.exclude or {}
    for _, exclude_ext in ipairs(exclude_exts) do
      if type(exclude_ext) == "string" and ext_lower == exclude_ext:lower() then
        return false
      end
    end
  end

  if self.enabled ~= nil then return self.enabled end
  if not opts.enabled then return false end
  if opts.avoid_small_docs then
    if type(opts.avoid_small_docs) == "number" then
      return self.dv:visual_line_count() > opts.avoid_small_docs
    else
      return self.dv:get_scrollable_size() > self.dv.size.y
    end
  end
  return true
end


local function get_diff_layout(dv)
  local diff = dv.diff_view_parent
  -- Backward compatibility with Pragtical 3.11 and 3.12. Remove the
  -- method check once the minimum version provides aligned diff rows.
  if diff and diff.get_aligned_layout then
    return diff:get_aligned_layout()
  end
end


local function content_rows(dv)
  local layout = get_diff_layout(dv)
  return layout and layout.total_rows or dv:visual_line_count()
end


function MiniMap:_on_mouse_pressed_normal(button, x, y, clicks)
  local overlaps = self:_overlaps_normal(x, y)
  local percent = MiniMap.super._on_mouse_pressed_normal(self, button, x, y, clicks)
  if overlaps == "track" and self:is_minimap_enabled() then
    -- We need to adjust the percentage to scroll to the line in the minimap
    -- that was "clicked"
    local minimap_row, _ = self:get_minimap_lines()
    local _, track_y, _, _ = self:_get_track_rect_normal()
    local row = math.floor(minimap_row + (y - track_y) / line_spacing)
    row = common.clamp(row, 1, content_rows(self.dv))
    local _, oy = self.dv:get_content_offset()
    local row_y = oy + style.padding.y + (row - 1) * self.dv:get_line_height()
    local nr = self.normal_rect
    percent = common.clamp((row_y - oy - (self.dv.size.y) / 2) / (nr.scrollable - self.dv.size.y), 0, 1)
  end
  return percent
end


local function get_visible_minrow(dv)
  local _, y, _, _ = dv:get_content_bounds()
  local lh = dv:get_line_height()
  return math.max(0, y / lh + 1)
end


function MiniMap:get_minimap_lines()
  local _, track_y, _, h = self:_get_track_rect_normal()
  local _, thumb_y, _, _ = self:_get_thumb_rect_normal()

  local nlines = math.floor(h / line_spacing)

  local minline = get_visible_minrow(self.dv)
  local top_lines = (thumb_y - track_y) / line_spacing
  local lines_start, offset = math.modf(minline - top_lines)
  local visual_count = content_rows(self.dv)
  if lines_start <= 1 and nlines >= visual_count then
    offset = 0
  end
  return common.clamp(lines_start, 1, visual_count), common.clamp(nlines, 1, visual_count), offset * line_spacing
end


function MiniMap:set_size(x, y, w, h, scrollable)
  if not self:is_minimap_enabled() then return MiniMap.super.set_size(self, x, y, w, h, scrollable) end
  -- If possible, use the size needed to only manage the visible minimap lines.
  -- This allows us to let Scrollbar manage the thumb.
  h = math.min(h, line_spacing * content_rows(self.dv))
  MiniMap.super.set_size(self, x, y, w, h, scrollable)
end


function MiniMap:draw_marker(start_offset, end_offset, color, kind)
  if not self.marker_origin then
    return MiniMap.super.draw_marker(self, start_offset, end_offset, color, kind)
  end

  local span = (end_offset - start_offset) * self.marker_scale
  local h = math.max(line_spacing, span)
  local y = self.marker_origin + start_offset * self.marker_scale - (h - span) / 2
  if y + h <= self.rect.y or y >= self.rect.y + self.rect.h then return end

  local opts = config.plugins.minimap
  local x, _, w = self:get_track_rect()
  if kind == "caret" then
    color = opts.caret_color or color
  elseif kind == "selection" then
    color = opts.selection_color or color
  else
    x, w = self.highlight_x, self.highlight_width
  end
  renderer.draw_rect(x, y, w, h, color)
end


function MiniMap:draw(view)
  if not self:is_minimap_enabled() then return MiniMap.super.draw(self, view) end
  local dv = self.dv
  local x, y, w, h = self:get_track_rect()
  if w <= 0 or h <= 0 then return end

  if config.plugins.minimap.draw_background then
    renderer.draw_rect(x, y, w, self.dv.size.y, style.minimap_background or style.background)
  end
  self:draw_thumb()

  local minimap_lines_start, minimap_lines_count, y_offset = self:get_minimap_lines()
  local line_selection_offset = line_spacing - char_height
  local visual_line_count = dv:visual_line_count()
  local first = minimap_lines_start
  local layout = get_diff_layout(dv)
  local side
  if layout then
    -- Keep blank alignment rows in the miniature at the same positions as
    -- the diff markers. Resolve only the first row, then walk the text rows.
    side = dv == dv.diff_view_parent.doc_view_a and layout.a or layout.b
    local ox, oy = dv:get_content_offset()
    local line, col = dv:resolve_screen_position(ox,
      oy + style.padding.y + (first - 1) * layout.line_height)
    first = dv:visual_row_from_position(line, col)
  end
  local last = math.min(first + minimap_lines_count - 1, visual_line_count)
  core.push_clip_rect(x, y, w, h)

  local opts = config.plugins.minimap
  self.highlight_width = math.min(opts.highlight_width, w)
  self.highlight_x = opts.highlight_align == "left" and x or x + w - self.highlight_width
  if DocView.draw_line_marker then
    self.marker_scale = line_spacing / dv:get_line_height()
    self.marker_origin = y - y_offset - (minimap_lines_start - 1) * line_spacing
      - style.padding.y * self.marker_scale
    -- Bound the work for providers with many markers outside this window.
    self.marker_first_line = dv:visual_position_from_row(first)
    self.marker_last_line = dv:visual_position_from_row(last)
    dv:draw_scrollbar_markers(self)
    self.marker_first_line, self.marker_last_line = nil, nil
    self.marker_origin, self.marker_scale = nil, nil
  else
    -- Backward compatibility with Pragtical before the scrollbar marker API.
    -- Remove this branch once all supported versions have DocView:draw_line_marker().
    local function row_y(line, col)
      local row = dv:visual_row_from_position(line, col)
      if side and side.starts[line] then
        row = side.starts[line] + row - side.native_starts[line] + 1
      end
      return y - y_offset + (row - minimap_lines_start) * line_spacing
    end
    for _, l1, c1, l2, c2 in dv.doc:get_selections() do
      local caret, anchor = row_y(l1, c1), row_y(l2, c2)
      local height = math.abs(caret - anchor) + 1 + line_selection_offset
      renderer.draw_rect(x, math.min(caret, anchor), w, height,
        opts.selection_color or style.selection)
      renderer.draw_rect(x, caret, w, line_spacing + line_selection_offset,
        opts.caret_color or style.caret)
    end
  end

  local gutter_width = opts.gutter_width

  -- time to draw the actual code, setup some local vars that are used in both highlighted and plain rendering.
  local line_y = y - y_offset + line_selection_offset

  -- when not using syntax highlighted rendering, just use the normal color but dim it 50%.
  local color = style.syntax["normal"]
  color = {color[1], color[2], color[3], color[4] * 0.5}

  -- we try to "batch" characters so that they can be rendered as just one rectangle instead of one for each.
  local batch_width = 0
  local batch_start = x
  local last_batch_end = -1
  -- Cached lines must still fill the track when it expands.
  local minimap_cutoff_x = math.max(opts.width, w)
  -- Even a single token may span megabytes. Four bytes per character
  -- cover the widest UTF-8 encoding that could still fit in the track.
  local max_bytes = 4 * (math.ceil(minimap_cutoff_x / char_spacing) + 1)
  local batch_syntax_type = nil
  local function flush_batch(type, cache)
    if batch_width > 0 then
      local lastidx = #cache
      local old_color = color
      color = style.syntax[type]
      if config.plugins.minimap.syntax_highlight and color ~= nil then
        -- fetch and dim colors
        color = {color[1], color[2], color[3], (color[4] or 255) * 0.5}
      else
        color = old_color
      end
      if #cache >= 3 then
        local last_color = cache[lastidx]
        if
          last_batch_end == batch_start -- no space skipped
          and (
                batch_syntax_type == type -- and same syntax
                or (                      -- or same color
                      last_color[1] == color[1]
                      and last_color[2] == color[2]
                      and last_color[3] == color[3]
                      and last_color[4] == color[4]
                   )
              )
        then
          batch_start = cache[lastidx - 2]
          batch_width = cache[lastidx - 1] + batch_width
          lastidx = lastidx - 3
        end
      end
      cache[lastidx + 1] = batch_start
      cache[lastidx + 2] = batch_width
      cache[lastidx + 3] = color
    end
    batch_syntax_type = type
    batch_start = batch_start + batch_width
    last_batch_end = batch_start
    batch_width = 0
  end

  if not highlighter_cache[dv.doc.highlighter] then
    highlighter_cache[dv.doc.highlighter] = {}
  end

  -- Wrapped rows share one token stream. Keep our place for this draw only,
  -- since the highlighter can replace the tokens between frames.
  local token_line, tokens, token_index, token_col
  local function build_cache(line, start_col, end_col)
    if line ~= token_line or start_col < token_col then
      local highlighter = dv.doc.highlighter
      token_line = line
      if start_col > 1 and highlighter.get_token_position then
        token_index, token_col, tokens = highlighter:get_token_position(line, start_col)
      else
        tokens = highlighter:get_line(line).tokens
        token_index, token_col = 1, 1
      end
    end
    local cache = {}
    local col = token_col
    for i = token_index, #tokens, 2 do
      local type, text = tokens[i], tokens[i + 1]
      local text_len = #text
      local token_start = col
      local token_end = col + text_len
      col = token_end
      if not end_col or token_start < end_col then
        if token_end > start_col then
          if not config.plugins.minimap.syntax_highlight then
            type = nil
          end
          local from = math.max(start_col, token_start) - token_start + 1
          local to = end_col and math.min(end_col - 1, token_end - 1) - token_start + 1 or text_len
          if to >= from + max_bytes then
            to = from + max_bytes - 1
            while text:byte(to + 1) >= 128 and text:byte(to + 1) < 192 do
              to = to - 1
            end
          end
          if from <= to then
            text = text:sub(from, to)
            local start = 1
            while true do
              -- find text followed spaces followed by newline
              local s, e, w, eol = string.ufind(text, "[^%s]*()[ \t]*()\n?", start)
              if not s then break end
              local nchars = w - s
              start = e + 1
              batch_width = batch_width + char_spacing * nchars

              local nspaces = 0
              for i=w,e do
                local whitespace = string.sub(text, i, i)
                if whitespace == "\t" then
                  nspaces = nspaces + config.plugins.minimap.tab_width
                elseif whitespace == " " then
                  nspaces = nspaces + 1
                end
              end
              -- not enough spaces; consider them part of the batch
              if nspaces < config.plugins.minimap.spaces_to_split then
                batch_width = batch_width + nspaces * char_spacing
              end
              -- line has ended or no more space in the minimap;
              -- we can go to the next line
              if eol <= w or batch_start + batch_width > minimap_cutoff_x then
                if batch_width > 0 then
                  flush_batch(type, cache)
                end
                break
              end
              -- enough spaces to split the batch
              if nspaces >= config.plugins.minimap.spaces_to_split then
                flush_batch(type, cache)
                batch_start = batch_start + nspaces * char_spacing
              end
            end
          end
        end
      end
      if (end_col and token_end >= end_col) or batch_start >= minimap_cutoff_x then
        -- The next row may start inside this token.
        token_index, token_col = i, token_start
        break
      end
    end
    return cache
  end

  -- per visual row
  for idx = first, last do
    local line, start_col = dv:visual_position_from_row(idx)
    if side then
      local row = side.starts[line] + idx - side.native_starts[line]
      line_y = y - y_offset + line_selection_offset
        + (row + 1 - minimap_lines_start) * line_spacing
      if line_y >= y + h then break end
    end
    local end_col
    if idx < visual_line_count then
      local next_line, next_col = dv:visual_position_from_row(idx + 1)
      if next_line == line then
        end_col = next_col
      end
    end

    batch_syntax_type = nil
    batch_start = 0
    batch_width = 0
    last_batch_end = -1

    if self.line_highlight_color ~= no_highlight then
      local highlight = self:line_highlight_color(line, dv)
      if highlight then
        renderer.draw_rect(self.highlight_x, line_y - line_selection_offset,
          self.highlight_width, line_spacing, highlight)
      end
    end
    local cache
    if start_col == 1 and not end_col then
      cache = highlighter_cache[dv.doc.highlighter][line]
      if not cache then
        cache = build_cache(line, 1)
        highlighter_cache[dv.doc.highlighter][line] = cache
      end
    else
      cache = build_cache(line, start_col, end_col)
    end
    -- draw from cache
    for i=1,#cache,3 do
      local batch_start = cache[i    ] + x + gutter_width
      local batch_width = cache[i + 1]
      local color       = cache[i + 2]
      renderer.draw_rect(batch_start, line_y, batch_width, char_height, color)
    end
    line_y = line_y + line_spacing
  end

  core.pop_clip_rect()
end


local old_docview_new = DocView.new
function DocView:new(doc)
  old_docview_new(self, doc)
  if self:is(DocView) then
    self.v_scrollbar = MiniMap(self, self.v_scrollbar)
  end
end


local old_doc_on_close = Doc.on_close
function Doc:on_close()
  old_doc_on_close(self)
  if highlighter_cache[self.highlighter] then
    highlighter_cache[self.highlighter] = nil
  end
end


local function get_all_docviews(node, t)
  t = t or {}
  if not node then return end
  if node.type == "leaf" then
    for i,v in ipairs(node.views) do
      if v:is(DocView) then
        table.insert(t, v)
      end
    end
  end
  get_all_docviews(node.a, t)
  get_all_docviews(node.b, t)
  return t
end


command.add(nil, {
  ["minimap:toggle-visibility"] = function()
    config.plugins.minimap.enabled = not config.plugins.minimap.enabled
    for i,v in ipairs(get_all_docviews(core.root_view.root_node)) do
      v.v_scrollbar.enabled = nil
    end
  end,
  ["minimap:toggle-syntax-highlighting"] = function()
    config.plugins.minimap.syntax_highlight = not config.plugins.minimap.syntax_highlight
  end
})

command.add("core.docview!", {
  ["minimap:toggle-visibility-for-current-view"] = function(dv)
    local sb = dv.v_scrollbar
    if sb.enabled ~= nil then
      sb.enabled = not sb.enabled
    else
      sb.enabled = not config.plugins.minimap.enabled
    end
  end
})

return MiniMap
