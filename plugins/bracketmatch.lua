--- mod-version:3.1
local core = require "core"
local style = require "core.style"
local command = require "core.command"
local keymap = require "core.keymap"
local DocView = require "core.docview"
local config = require "core.config"
local common = require "core.common"

-- Colors can be configured as follows:
--   underline color  = `style.bracketmatch_color`
--   bracket color    = `style.bracketmatch_char_color`
--   background color = `style.bracketmatch_block_color`
--   frame color      = `style.bracketmatch_frame_color`

config.plugins.bracketmatch = common.merge({
  -- highlight the current bracket too
  highlight_both = true,
  -- can be "underline", "block", "frame", "none"
  style = "underline",
   -- color the bracket
  color_char = false,
  -- the size of the lines used in "underline" and "frame"
  line_size = math.ceil(1 * SCALE),
   -- The config specification used by the settings gui
  config_spec = {
    name = "Bracket Match",
    {
      label = "Highlight Both",
      description = "Highlight the current bracket too.",
      path = "highlight_both",
      type = "toggle",
      default = true
    },
    {
      label = "Style",
      description = "The visual indicator for pair brackets.",
      path = "style",
      type = "selection",
      default = "underline",
      values = {
        {"Underline", "underline"},
        {"Block", "block"},
        {"Frame", "frame"},
        {"None", "none"}
      }
    },
    {
      label = "Colorize Bracket",
      description = "Change the color of the matching brackets.",
      path = "color_char",
      type = "toggle",
      default = false
    },
    {
      label = "Line Size",
      description = "Height of the underline on matching brackets.",
      path = "line_size",
      type = "number",
      default = 1,
      min = 1,
      step = 1,
      --- @param value number
      --- @return number
      get_value = function(value)
        return math.floor(value / SCALE)
      end,
      --- @param value number
      --- @return number
      set_value = function(value)
        return math.ceil(value * SCALE)
      end
    }
  }
}, config.plugins.bracketmatch)


local SCAN_CHUNK = 128 * 1024
local bracket_maps = {
  -- [     ]    (     )    {      }
  { [91] = 93, [40] = 41, [123] = 125, direction =  1 },
  -- ]     [    )     (    }      {
  { [93] = 91, [41] = 40, [125] = 123, direction = -1 },
}


-- Older editors have no sparse token index. Seek once per line there too.
local function token_position(doc, line, col)
  local highlighter = doc.highlighter
  if highlighter.get_token_position then
    return highlighter:get_token_position(line, col)
  end
  local tokens = highlighter:get_line(line).tokens
  local i, first = 1, 1
  while tokens[i] and first + #tokens[i + 1] <= col do
    first, i = first + #tokens[i + 1], i + 2
  end
  return i, first, tokens
end


local function get_token_at(doc, line, col)
  local i, _, tokens = token_position(doc, line, col)
  return tokens[i]
end


--- @param type string?
--- @return string
local function get_token_context(type)
  if type == "comment" or type == "string" then
    return type
  end
  return "code"
end


-- Walk the token stream in the same direction as the bracket scan.
-- Delimiters are ASCII, so byte scanning also works on UTF-8 lines.
local function get_matching_bracket(doc, line, col, limit, open, close, direction)
  local stop = line + limit * direction
  local depth, scanned = 0, 0
  local context
  while line ~= stop and doc.lines[line] do
    local text = doc.lines[line]
    local index, first, tokens
    for pos = col, direction == 1 and #text or 1, direction do
      local byte = text:byte(pos)
      if byte == open or byte == close then
        if not index then
          index, first, tokens = token_position(doc, line, pos)
          context = context or get_token_context(tokens[index])
        elseif direction == 1 then
          while tokens[index] and first + #tokens[index + 1] <= pos do
            first, index = first + #tokens[index + 1], index + 2
          end
        else
          while index > 1 and first > pos do
            first, index = first - #tokens[index - 1], index - 2
          end
        end
        if get_token_context(tokens[index]) == context then
          depth = depth + (byte == open and 1 or -1)
          if depth == 0 then return line, pos end
        end
      end
      scanned = scanned + 1
      if scanned == SCAN_CHUNK and limit < math.huge then
        scanned = 0
        coroutine.yield(false)
      end
    end
    line = line + direction
    col = direction == 1 and 1 or (doc.lines[line] and #doc.lines[line])
  end
end


local state = {}
local select_adj = 0

--- @param line_limit integer?
local function update_state(line_limit)
  line_limit = line_limit or math.huge

  -- reset if we don't have a document (eg. DocView isn't focused)
  local doc = core.active_view.doc
  if not doc then
    state = {}
    return
  end

  -- early exit if nothing has changed since the last call
  local line, col = doc:get_selection()
  local change_id = doc:get_change_id()
  if  state.doc == doc and state.line == line and state.col == col
  and state.change_id == change_id and state.limit == line_limit
  and state.syntax == doc.syntax
  and (not state.waiting or doc.highlighter.lines[line] and doc.highlighter.lines[line].resume) then
    return
  end

  -- find matching bracket if we're on a bracket
  state = {
    change_id = change_id, doc = doc, syntax = doc.syntax,
    line = line, col = col, limit = line_limit
  }
  for _, map in ipairs(bracket_maps) do
    for i = 0, -1, -1 do
      local line, col = doc:position_offset(line, col, i)
      local open = doc.lines[line]:byte(col)
      local close = map[open]
      if close then
        -- i == 0 if the cursor is on the left side of a bracket (or -1 when on right)
        select_adj = i + 1 -- if i == 0 then select_adj = 1 else select_adj = 0 end
        -- A resume can replace the unfinished tail during a long scan.
        if line_limit < math.huge and #doc.lines[line] > SCAN_CHUNK
          and doc.highlighter:get_line(line).resume then
          state.waiting = true
          return
        end
        local scan = coroutine.wrap(get_matching_bracket)
        local l, c = scan(doc, line, col, line_limit, open, close, map.direction)
        if l == false then
          -- Continue expensive automatic matches between frames. A new
          -- selection or edit replaces state and cancels the pending scan.
          local pending = state
          core.add_thread(function()
            while state == pending do
              local target, column = scan()
              if target ~= false then
                state.line2, state.col2 = target, column
                core.redraw = true
                return
              end
              coroutine.yield()
            end
          end)
        else
          state.line2, state.col2 = l, c
        end
        return
      end
    end
  end
end


local update = DocView.update

--- @param ... any
function DocView:update(...)
  update(self, ...)
  update_state(100)
end


--- @param dv core.docview
--- @param x number
--- @param y number
--- @param screen_x number
--- @param screen_y number
--- @param width number
--- @param height number
--- @param line integer
--- @param col integer
--- @param bg_color renderer.color | boolean
--- @param char_color renderer.color | boolean
local function redraw_char(dv, x, y, screen_x, screen_y, width, height, line, col, bg_color, char_color)
  local token = get_token_at(dv.doc, line, col)
  if not char_color then
    char_color = style.syntax[token]
  end
  local font = style.syntax_fonts[token] or dv:get_font()
  local char = string.sub(dv.doc.lines[line], col, col)

  if not bg_color then
    -- redraw background
    core.push_clip_rect(screen_x, screen_y, width, height)
    local dlt = DocView.draw_line_text
    DocView.draw_line_text = function() end
    dv:draw_line_body(line, x, y)
    DocView.draw_line_text = dlt
    core.pop_clip_rect()
  else
    renderer.draw_rect(screen_x, screen_y, width, height, bg_color)
  end
  -- redraw char
  renderer.draw_text(font, char, screen_x, screen_y + dv:get_line_text_y_offset(), char_color)
end


--- @param dv core.docview
--- @param x number
--- @param y number
--- @param line integer
--- @param col integer
--- @param width integer
local function draw_decoration(dv, x, y, line, col, width)
  -- Measuring the far end of a huge unwrapped line can dominate the scan.
  if #dv.doc.lines[line] > SCAN_CHUNK and not dv.wrapped_settings
    and col > dv:get_x_offset_col(line, dv.scroll.x + dv.size.x) then return end
  local conf = config.plugins.bracketmatch
  local color = style.bracketmatch_color or style.syntax["function"]
  local char_color = style.bracketmatch_char_color
                     or (conf.style == "block" and style.background or style.syntax["keyword"])
  local block_color = style.bracketmatch_block_color or style.line_number2
  local frame_color = style.bracketmatch_frame_color or style.line_number2

  local thickness = conf.line_size

  -- position data
  local screen_x, screen_y = dv:get_line_screen_position(line, col)
  local screen_x2 = dv:get_line_screen_position(line, col + width)
  local screen_w = math.abs(screen_x2 - screen_x)
  local lh = dv:get_line_height()

  -- color char or block style
  if conf.color_char or conf.style == "block" then
    for i = 1, width, 1 do
      local char_col = col + i - 1
      local char_x, char_y = dv:get_line_screen_position(line, char_col)
      local char_x2 = dv:get_line_screen_position(line, char_col + 1)
      local char_w = math.abs(char_x2 - char_x)
      redraw_char(dv, x, y, char_x, char_y, char_w, lh, line, char_col,
                  conf.style == "block" and block_color, conf.color_char and char_color)
    end
  end

  -- draw decoration
  if conf.style == "underline" then
    renderer.draw_rect(screen_x, screen_y + lh - thickness, screen_w, thickness, color)
  elseif conf.style == "frame" then
    renderer.draw_rect(screen_x - thickness, screen_y - thickness, screen_w + thickness, thickness, frame_color) --top
    renderer.draw_rect(screen_x, screen_y + lh - thickness, screen_w, thickness, frame_color) --bottom
    renderer.draw_rect(screen_x - thickness, screen_y, thickness, lh, frame_color) --left
    renderer.draw_rect(screen_x2 - thickness, screen_y, thickness, lh, frame_color) --right
  end
end


local draw_line_text = DocView.draw_line_text

--- @param line integer
--- @param x number
--- @param y number
--- @return number
function DocView:draw_line_text(line, x, y)
  local lh = draw_line_text(self, line, x, y)
  local width = 1
  if self.doc == state.doc and state.line2 then
    if line == state.line and config.plugins.bracketmatch.highlight_both then
      local offset = 0
      if state.line == state.line2 and math.abs(state.col + select_adj - 1 - state.col2) == 1 then
        width = 2
        if state.col > state.col2 then
          offset = -1
        end
        if state.col2 > state.col + select_adj then
          offset = 1
        end
      end
      draw_decoration(self, x, y, line, state.col + select_adj + offset - 1, width)
    end
    if line == state.line2 and width == 1 then
      draw_decoration(self, x, y, line, state.col2, width)
    end
  end
  return lh
end


command.add("core.docview", {
  ["bracket-match:move-to-matching"] = function(dv)
    update_state()
    if state.line2 then
      dv.doc:set_selection(state.line2, state.col2)
    end
  end,
  ["bracket-match:select-to-matching"] = function(dv)
    update_state()
    if state.line2 then
        dv.doc:set_selection(state.line, state.col, state.line2, state.col2 + select_adj)
    end
  end,
})

keymap.add {
  ["ctrl+m"] = "bracket-match:move-to-matching",
  ["ctrl+shift+m"] = "bracket-match:select-to-matching",
}
