-- mod-version:3.11
local core = require "core"
local command = require "core.command"
local common = require "core.common"
local config = require "core.config"
local style = require "core.style"
local DocView = require "core.docview"

config.plugins.indentguide = common.merge({
  enabled = true,
  highlight = true,
  highlight_distance = 3000,
  -- Only draw guides that match the scopes detected by codefold.lua.
  use_codefold = true,
  -- The config specification used by the settings gui
  config_spec = {
    name = "Indent Guide",
    {
      label = "Enable",
      description = "Toggle the drawing of indentation indicator lines.",
      path = "enabled",
      type = "toggle",
      default = true
    },
    {
      label = "Highlight Line",
      description = "Toggle the highlight of the current indentation indicator lines.",
      path = "highlight",
      type = "toggle",
      default = true
    },
    {
      label = "Maximum Highlight Distance",
      description = "A high value can cause performance issues on documents with tens of thousands of lines.",
      path = "highlight_distance",
      type = "number",
      min = 100,
      default = 3000
    },
    {
      label = "Use Code Folding Scopes",
      description = "Only draw guides that match the fold scopes detected by the code folding plugin.",
      path = "use_codefold",
      type = "toggle",
      default = true
    }
  }
}, config.plugins.indentguide)

local indentguide = {}

function indentguide.get_line_spaces(doc, line, dir)
  local _, indent_size = doc:get_indent_info()
  local text = doc.lines[line]
  if not text or #text == 1 then
    return -1
  end
  local s, e = text:find("^%s*")
  if e == #text then
    return indentguide.get_line_spaces(doc, line + dir, dir)
  end
  local n = 0
  for _,b in pairs({text:byte(s, e)}) do
    n = n + (b == 9 and indent_size or 1)
  end
  return n
end


function indentguide.get_line_indent_guide_spaces(doc, line)
  if doc.lines[line]:find("^%s*\n") then
    return math.max(
      indentguide.get_line_spaces(doc, line - 1, -1),
      indentguide.get_line_spaces(doc, line + 1,  1))
  end
  return indentguide.get_line_spaces(doc, line)
end


---Returns the fold regions computed by the codefold plugin for the given
---view, or nil when code folding is not active for it.
---@param self core.docview
---@return table? regions
local function get_codefold_regions(docview)
  if not config.plugins.indentguide.use_codefold then
    return nil
  end
  local codefold_config = config.plugins.codefold
  if type(codefold_config) ~= "table" or not codefold_config.enabled then
    return nil
  end
  if docview.code_folding_disabled then
    return nil
  end
  local regions = docview.cf_regions
  if type(regions) ~= "table" then
    return nil
  end
  if #regions == 0 and docview.cf_state_loaded ~= true then
    return nil
  end
  return regions
end

---Computes the guide levels of every visible line from the codefold regions.
---A line gets a guide at level N only when a fold region with indent == N
---encloses it, and never at or past the column where the code of the line itself starts.
---@param self core.docview
---@param regions table[] sorted by region.start
local function update_scope_guides(docview, regions)
  docview.indentguide_mode = "scope"
  docview.indentguide_levels = {}
  docview.indentguide_highlight = {}
  docview.indentguide_indents = {}
  docview.indentguide_indent_active = {}

  local line_count = #docview.doc.lines

  local visible = {}
  local minline, maxline
  for _, line in docview:each_visible_line() do
    if line and line >= 1 and line <= line_count then
      visible[line] = true
      if not minline or line < minline then minline = line end
      if not maxline or line > maxline then maxline = line end
    end
  end
  if not minline then return end

  local own = {}
  local function get_own(line)
    if own[line] == nil then
      own[line] = indentguide.get_line_indent_guide_spaces(docview.doc, line)
    end
    return own[line]
  end

  -- Collect the indent level of every fold region enclosing a visible line.
  local level_sets = {}
  for _, region in ipairs(regions) do
    local start = region.start
    if start >= maxline then break end
    if region.stop >= minline then
      local from = math.max(start + 1, minline)
      local to = math.min(region.stop, maxline)
      for line = from, to do
        if visible[line] and get_own(line) > region.indent then
          local set = level_sets[line]
          if not set then
            set = {}
            level_sets[line] = set
          end
          set[region.indent] = true
        end
      end
    end
  end

  local levels = {}
  for line, set in pairs(level_sets) do
    local list = {}
    for lvl in pairs(set) do
      list[#list + 1] = lvl
    end
    table.sort(list)
    levels[line] = list
  end
  docview.indentguide_levels = levels

  if not config.plugins.indentguide.highlight then
    return
  end

  for _, line in docview.doc:get_selections() do
    if type(line) == "number" and line >= 1 and line <= line_count then
      local starting, enclosing
      for _, region in ipairs(regions) do
        if region.start > line then break end
        if region.start == line then
          if not starting or region.indent > starting.indent then
            starting = region
          end
        elseif line <= region.stop then
          if not enclosing or region.indent > enclosing.indent then
            enclosing = region
          end
        end
      end
      local region = starting or enclosing
      if region then
        local from = math.max(region.start + 1, minline)
        local to = math.min(region.stop, maxline)
        for l = from, to do
          if visible[l] then
            docview.indentguide_highlight[l] = region.indent
          end
        end
      end
    end
  end
end

local function update_classic_guides(self)
  self.indentguide_mode = "classic"
  self.indentguide_levels = {}
  self.indentguide_highlight = {}

  local function get_indent(line)
    if line < 1 or line > #self.doc.lines then return -1 end
    if not self.indentguide_indents[line] then
      self.indentguide_indents[line] = indentguide.get_line_indent_guide_spaces(self.doc, line)
    end
    return self.indentguide_indents[line]
  end

  self.indentguide_indents = {}
  self.indentguide_indent_active = {}

  local minline, maxline = self:get_visible_line_range()
  for _, line in self:each_visible_line() do
    if line and line >= 1 and line <= #self.doc.lines then
      self.indentguide_indents[line] = indentguide.get_line_indent_guide_spaces(self.doc, line)
    end
  end

  if not config.plugins.indentguide.highlight then
    return
  end

  local max_distance = config.plugins.indentguide.highlight_distance

  local _, indent_size = self.doc:get_indent_info()
  for _, line in self.doc:get_selections() do
    local offset = self:offset_from_position(line, 1)
    if
      offset
      and
      (offset > minline or minline - offset < max_distance)
      and
      (offset < maxline or offset - maxline < max_distance)
    then
      local lvl = get_indent(line)
      local top, bottom

      if not self.indentguide_indent_active[line]
      or self.indentguide_indent_active[line] > lvl then

        -- check if we're the header or the footer of a block
        if get_indent(line + 1) > lvl and get_indent(line + 1) <= lvl + indent_size then
          top = true
          lvl = get_indent(line + 1)
        elseif get_indent(line - 1) > lvl and get_indent(line - 1) <= lvl + indent_size then
          bottom = true
          lvl = get_indent(line - 1)
        end

        self.indentguide_indent_active[line] = lvl
        local stop_lvl = math.max(0, lvl - indent_size)

        -- check if the visible lines before the current are part of the block
        local offset_i = offset - 1
        if offset_i >= minline and not top then
          repeat
            local i = self:position_from_offset(offset_i)
            if not i then break end
            if get_indent(i) <= stop_lvl then break end
            self.indentguide_indent_active[i] = lvl
            offset_i = offset_i - 1
          until offset_i < minline
        end
        -- check if the visible lines after the current are part of the block
        offset_i = offset + 1
        if offset_i <= maxline and not bottom then
          repeat
            local i = self:position_from_offset(offset_i)
            if not i then break end
            if get_indent(i) <= stop_lvl then break end
            self.indentguide_indent_active[i] = lvl
            offset_i = offset_i + 1
          until offset_i > maxline
        end
      end
    end
  end
end

local docview_update = DocView.update
function DocView:update()
  docview_update(self)

  if not config.plugins.indentguide.enabled or not self:is(DocView) or not self.doc then
    return
  end

  local regions = get_codefold_regions(self)
  if regions then
    update_scope_guides(self, regions)
  else
    update_classic_guides(self)
  end
end


function indentguide.get_width()
  return math.max(1, SCALE)
end


local function draw_indent_guide_classic(docview, line, x, y)
  local spaces = docview.indentguide_indents[line] or -1
  if spaces > 0 then
    local _, indent_size = docview.doc:get_indent_info()
    local w = indentguide.get_width()
    local h = docview:get_line_visual_height(line)
    local font = docview:get_font()
    local space_sz = font:get_width(" ")
    local active_lvl = docview.indentguide_indent_active[line] or -1
    for i = 0, spaces - 1, indent_size do
      local color = style.guide or style.selection
      if i < active_lvl and i + indent_size >= active_lvl then
        color = style.guide_highlight or style.accent
      end
      local sw = space_sz * i
      renderer.draw_rect(math.ceil(x + sw), y, w, h, color)
    end
  end
end


local function draw_indent_guide_scope(docview, line, x, y)
  local levels = docview.indentguide_levels and docview.indentguide_levels[line]
  if levels then
    local font = docview:get_font()
    local space_sz = font:get_width(" ")
    local w = indentguide.get_width()
    local h = docview:get_line_visual_height(line)
    local hlvl = docview.indentguide_highlight and docview.indentguide_highlight[line] or nil
    for _, lvl in ipairs(levels) do
      local color = style.guide or style.selection
      if hlvl and lvl == hlvl then
        color = style.guide_highlight or style.accent
      end
      renderer.draw_rect(math.ceil(x + space_sz * lvl), y, w, h, color)
    end
  end    
end


local draw_line_text = DocView.draw_line_text
function DocView:draw_line_text(line, x, y)
  if config.plugins.indentguide.enabled and self:is(DocView) then
    if self.indentguide_mode == "classic" then
      draw_indent_guide_classic(self, line, x, y)
    elseif self.indentguide_mode == "scope" then
      draw_indent_guide_scope(self, line, x, y)
    end
  end
  return draw_line_text(self, line, x, y)
end


command.add(nil, {
  ["indent-guide:toggle"] = function()
    config.plugins.indentguide.enabled = not config.plugins.indentguide.enabled
    core.log(
      "Indent Guide: %s",
      config.plugins.indentguide.enabled and "Enabled" or "Disabled"
    )
  end,

  ["indent-guide:toggle-highlight"] = function()
    config.plugins.indentguide.highlight = not config.plugins.indentguide.highlight
    core.log(
      "Indent Guide Highlight: %s",
      config.plugins.indentguide.highlight and "Enabled" or "Disabled"
    )
  end,

  ["indent-guide:toggle-codefold-sync"] = function()
    config.plugins.indentguide.use_codefold = not config.plugins.indentguide.use_codefold
    core.log(
      "Indent Guide Codefold Sync: %s",
      config.plugins.indentguide.use_codefold and "Enabled" or "Disabled"
    )
  end
})

return indentguide
