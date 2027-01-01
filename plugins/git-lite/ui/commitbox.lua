-- Multiline commit message editor embedded in the sidebar.
local style = require "core.style"
local Doc = require "core.doc"
local DocView = require "core.docview"

local MAX_LINES = 8

---@class plugins.git-lite.commitbox : core.docview
local CommitBox = DocView:extend()

function CommitBox:__tostring() return "GitCommitBox" end

-- Saving the message as a file makes no sense.
CommitBox.disable_save = true

function CommitBox:new()
  CommitBox.super.new(self, Doc(nil, nil, true))
  self.font = "font"
end

function CommitBox:get_name()
  return "Commit Message"
end

function CommitBox:get_gutter_width()
  local padding = style.padding.x / 2
  return padding, padding
end

function CommitBox:draw_line_gutter()
  return self:get_line_height()
end

function CommitBox:get_message()
  return (self.doc:get_text(1, 1, math.huge, math.huge):gsub("%s+$", ""))
end

function CommitBox:set_message(text)
  self.doc:remove(1, 1, math.huge, math.huge)
  self.doc:insert(1, 1, text)
  self.doc:set_selection(#self.doc.lines, math.huge)
  self.doc:clear_undo_redo()
end

-- No scrolling past the end, or the growing box would keep its old offset.
function CommitBox:get_scrollable_size()
  return #self.doc.lines * self:get_line_height() + style.padding.y * 2
end

---Height needed to show the message, within limits.
function CommitBox:get_preferred_height()
  local lines = math.min(math.max(#self.doc.lines, 1), MAX_LINES)
  return lines * self:get_line_height() + style.padding.y * 2
end

return CommitBox
