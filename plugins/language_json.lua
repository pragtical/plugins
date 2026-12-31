-- mod-version:3 priority:110
local syntax = require "core.syntax"

-- Consume runs of text and escapes without saving a backtracking point per character.
local quoted_string = [["(?:[^"\\]++|\\.)*+"]]

syntax.add {
  name = "JSON",
  files = {
    "%.json$",
    "%.cjson$",
    "%.jsonc$",
    "%.ipynb$",
  },
  comment = "//",
  block_comment = {"/*", "*/"},
  patterns = {
    -- cjson support
    { pattern = "//.*", type = "comment" },
    { pattern = { "/%*", "%*/" }, type = "comment" },

    { regex = quoted_string .. [[()\s*:]], type = { "keyword", "normal" } }, -- key
    { regex = quoted_string, type = "string" }, -- value
    { pattern = "0x[%da-fA-F]+", type = "number" },
    { regex = "-?(?:\\d+\\.(?!\\.)\\d*|\\.\\d\\d*|\\d+)(?:[eE][+-]?\\d+)?",  type = "number" },
    { pattern = "-?%.?%d+", type = "number" },
    { pattern = "null", type = "literal" },
    { pattern = "true", type = "literal" },
    { pattern = "false", type = "literal" }
  },
  symbols = { }
}
