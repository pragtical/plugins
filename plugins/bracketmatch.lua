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


local bracket_maps = {
  -- [     ]    (     )    {      }
  { [91] = 93, [40] = 41, [123] = 125, direction =  1 },
  -- ]     [    )     (    }      {
  { [93] = 91, [41] = 40, [125] = 123, direction = -1 },
}


--- @param doc core.doc
--- @param line integer
--- @param col integer
--- @return string? type
--- @return string? text
local function get_token_at(doc, line, col)
  local column = 0
  for _,type,text in doc.highlighter:each_token(line) do
    column = column + #text
    if column >= col then return type, text end
  end
end


--- @param type string?
--- @return string
local function get_token_context(type)
  if type == "comment" or type == "string" then
    return type
  end
  return "code"
end


--- @param doc core.doc
--- @param line integer
--- @param col integer
--- @param line_limit integer
--- @param open_byte integer
--- @param close_byte integer
--- @param direction integer
--- @param context string
--- @return integer? line
--- @return integer? col
local function get_matching_bracket(
  doc, line, col, line_limit, open_byte, close_byte, direction, context
)
  local end_line = line + line_limit * direction
  local depth = 0

  while line ~= end_line do
    local byte = doc.lines[line]:byte(col)
    if byte == open_byte or byte == close_byte then
      local type = get_token_at(doc, line, col)
      if get_token_context(type) == context then
        if byte == open_byte then
          depth = depth + 1
        else
          depth = depth - 1
          if depth == 0 then return line, col end
        end
      end
    end

    local prev_line, prev_col = line, col
    line, col = doc:position_offset(line, col, direction)
    if line == prev_line and col == prev_col then
      break
    end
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
  and state.change_id == change_id and state.limit == line_limit then
    return
  end

  -- find matching bracket if we're on a bracket
  local line2, col2
  for _, map in ipairs(bracket_maps) do
    for i = 0, -1, -1 do
      local line, col = doc:position_offset(line, col, i)
      local open = doc.lines[line]:byte(col)
      local close = map[open]
      if close then
        local context = get_token_context(get_token_at(doc, line, col))
        -- i == 0 if the cursor is on the left side of a bracket (or -1 when on right)
        select_adj = i + 1 -- if i == 0 then select_adj = 1 else select_adj = 0 end
        line2, col2 = get_matching_bracket(
          doc, line, col, line_limit, open, close, map.direction, context
        )
        goto found
      end
    end
  end
  ::found::

  -- update
  state = {
    change_id = change_id,
    doc = doc,
    line = line,
    col = col,
    line2 = line2,
    col2 = col2,
    limit = line_limit,
  }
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
