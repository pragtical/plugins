-- Places the sidebar, sharing the tree view's pane like an activity bar.
local core = require "core"
local common = require "core.common"
local config = require "core.config"
local command = require "core.command"
local style = require "core.style"
local model = require "plugins.git-lite.model"

local panel = {
  ---@type plugins.git-lite.sidebar
  sidebar = nil,
  ---@type plugins.treeview? Set when sharing its pane
  tree = nil,
}

function panel.focus_editor()
  local view = core.root_view:get_primary_node().active_view
  if view then core.set_active_view(view) end
end

local function has_focus(view)
  return view and (core.active_view == view or core.active_view == view.input)
end

function panel.is_shown()
  local sidebar, tree = panel.sidebar, panel.tree
  if tree then
    return tree.node.active_view == sidebar and tree.visible
  end
  return sidebar.visible
end

---Put another view into the tree's pane, keeping the pane's width.
local function swap(from, to)
  local node = panel.tree.node
  if from.hide_tooltip then from:hide_tooltip() end
  from:on_mouse_left()
  if core.root_view.overlapping_view == from then
    core.root_view:set_hovered_view(nil)
  end
  local focused = has_focus(from)
  to.size.x, to.init_size = from.size.x, false
  node.views = { to }
  node.active_view = to
  if focused then panel.focus_editor() end
  core.root_view.root_node:update_layout()
  core.redraw = true
end

function panel.show()
  local sidebar, tree = panel.sidebar, panel.tree
  if tree then
    if tree.node.active_view == tree then swap(tree, sidebar) end
    tree.visible = true
  end
  sidebar.visible = true
  model.refresh()
end

---Return to the tree, or hide the sidebar when it has its own pane.
function panel.hide()
  local sidebar, tree = panel.sidebar, panel.tree
  if tree then
    if tree.node.active_view == sidebar then swap(sidebar, tree) end
  else
    sidebar.visible = false
    if has_focus(sidebar) then panel.focus_editor() end
  end
  core.redraw = true
end

function panel.toggle()
  if panel.is_shown() then panel.hide() else panel.show() end
end

local function change_count()
  local repo = model.current
  if not repo then return 0 end
  local seen, count = {}, 0
  for _, key in ipairs({ "staged", "changes", "conflicts" }) do
    for _, entry in ipairs(repo[key]) do
      if not seen[entry.path] then
        seen[entry.path], count = true, count + 1
      end
    end
  end
  return count
end

---A branch drawn with rectangles, the icon font has no glyph for it.
local function draw_branch_icon(x, y, w, h, color)
  local unit = math.max(1, math.floor(h / 12))
  local left = math.floor(x + w / 2 - unit * 4)
  local top = math.floor(y + h / 2 - unit * 5)
  local function rect(cx, cy, cw, ch)
    renderer.draw_rect(
      left + cx * unit, top + cy * unit, cw * unit, ch * unit, color
    )
  end
  rect(0, 0, 3, 3)
  rect(0, 7, 3, 3)
  rect(6, 1, 3, 3)
  rect(1, 3, 1, 4)
  rect(7, 4, 1, 2)
  rect(2, 5, 6, 1)
end

local function add_toolbar_button(toolbar)
  local item = { symbol = "", command = "git:toggle-view" }
  table.insert(toolbar.toolbar_commands, 2, item)

  local draw = toolbar.draw
  function toolbar:draw(...)
    draw(self, ...)
    if not self:is_visible() then return end
    for entry, x, y, w, h in self:each_item() do
      if entry == item then
        local color = panel.is_shown() and style.accent
          or entry == self.hovered_item and style.text or style.dim
        draw_branch_icon(x, y, w, h, color)
        local count = change_count()
        if count > 0 then
          local label = count > 99 and "99+" or tostring(count)
          local font = style.font
          local height = math.floor(h * 0.6)
          local width = math.max(height, font:get_width(label) * 0.8 + 2 * SCALE)
          local bx = math.min(x + w - width / 2, self.position.x + self.size.x - width)
          local by = y + h - height * 0.7
          renderer.draw_rect(bx, by, width, height, style.accent)
          self.badge_font = self.badge_font
            and self.badge_scale == SCALE and self.badge_font
            or font:copy(font:get_size() * 0.7)
          self.badge_scale = SCALE
          common.draw_text(
            self.badge_font, style.background, label, "center",
            bx, by, width, height
          )
        end
      end
    end
  end
end

---@param sidebar plugins.git-lite.sidebar
function panel.setup(sidebar)
  panel.sidebar = sidebar
  local tree = config.plugins.treeview ~= false
    and package.loaded["plugins.treeview"]

  if tree and config.plugins["git-lite"].position == "explorer" then
    panel.tree = tree
    sidebar.tree = tree
    -- Commands that act on the tree need it on screen.
    local focus = command.map["treeview:toggle-focus"]
    if focus then
      local perform = focus.perform
      focus.perform = function(...)
        panel.hide()
        return perform(...)
      end
    end
  else
    sidebar.node = core.root_view:get_primary_node():split(
      "right", sidebar, { x = true }, true
    )
    sidebar.visible = config.plugins["git-lite"].visible
  end

  if tree and tree.toolbar then add_toolbar_button(tree.toolbar) end
end

return panel
