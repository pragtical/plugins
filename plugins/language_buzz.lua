-- mod-version:3
-- Author: Rohan Vashisht: https://github.com/rohanvashisht1234/
local syntax = require "core.syntax"

local expression = {}

-- Double quotes end at a newline. Backticks allow multiline interpolation.
local function string_contents(text)
  return {
    patterns = {
      { pattern = "\\[^\n]", type = "character.special" },
      { pattern = { "{", "}" }, type = "keyword2", syntax = expression },
      { pattern = text, type = "string" },
      { pattern = ".", type = "string" },
    },
    symbols = {},
  }
end

local definition = {
  name = "Buzz",
  files = { "%.buzz$" },
  headers = "^#![^\n]*[/ ]buzz%f[^%w_]",
  comment = "//",
  patterns = {
    { pattern = "^#!.*", type = "comment" },
    { pattern = "//.*", type = "comment" },

    -- Patterns and quoted identifiers do not interpolate expressions.
    { pattern = { '%$"', '["\n]', '\\' }, type = "string" },
    { pattern = { '@"', '["\n]', '\\' }, type = "symbol" },
    { pattern = "'\\[^\n]'", type = "number" },
    { pattern = "'[^\n]'", type = "number" },
    {
      pattern = { '"', '["\n]', '\\' },
      type = "string",
      syntax = string_contents('[^"{\\\n]+'),
    },
    {
      pattern = { "`", "`", "\\" },
      type = "string",
      syntax = string_contents("[^`{\\]+"),
    },
    { pattern = { "{", "}" }, type = "normal", syntax = expression },

    { pattern = "0x%x[%x_]*", type = "number" },
    { pattern = "0b[01][01_]*", type = "number" },
    { pattern = "%d[%d_]*%.%d[%d_]*", type = "number" },
    { pattern = "%d[%d_]*", type = "number" },
    { pattern = "as[?!]", type = "keyword" },
    { pattern = "[!+%-/*%%?:=><|&~^.\\]", type = "operator" },

    { pattern = "fun()%s+()[%a_][%w_]*", type = { "keyword", "normal", "function" } },
    { pattern = "final()%s+()[%a_][%w_]*", type = { "keyword", "normal", "literal" } },
    { pattern = "var()%s+()[%a_][%w_]*", type = { "keyword", "normal", "literal" } },
    { pattern = "object()%s+()[%a_][%w_]*", type = { "keyword", "normal", "literal" } },
    { pattern = "enum()%s+()[%a_][%w_]*", type = { "keyword", "normal", "literal" } },
    { pattern = "protocol()%s+()[%a_][%w_]*", type = { "keyword", "normal", "literal" } },
    { pattern = "[%a_][%w_]*%f[(]", type = "function" },
    { pattern = "[%a_][%w_]*", type = "normal" },
  },
  symbols = {
    ["Function"] = "keyword",
    ["and"] = "keyword",
    ["any"] = "keyword",
    ["as"] = "keyword",
    ["bool"] = "keyword",
    ["break"] = "keyword",
    ["catch"] = "keyword",
    ["continue"] = "keyword",
    ["do"] = "keyword",
    ["double"] = "keyword",
    ["else"] = "keyword",
    ["enum"] = "keyword",
    ["export"] = "keyword",
    ["extern"] = "keyword",
    ["fib"] = "keyword",
    ["final"] = "keyword",
    ["for"] = "keyword",
    ["foreach"] = "keyword",
    ["from"] = "keyword",
    ["fun"] = "keyword",
    ["if"] = "keyword",
    ["import"] = "keyword",
    ["in"] = "keyword",
    ["int"] = "keyword",
    ["is"] = "keyword",
    ["match"] = "keyword",
    ["mut"] = "keyword",
    ["namespace"] = "keyword",
    ["obj"] = "keyword",
    ["object"] = "keyword",
    ["or"] = "keyword",
    ["out"] = "keyword",
    ["pat"] = "keyword",
    ["protocol"] = "keyword",
    ["resolve"] = "keyword",
    ["resume"] = "keyword",
    ["return"] = "keyword",
    ["rg"] = "keyword",
    ["static"] = "keyword2",
    ["str"] = "keyword",
    ["test"] = "keyword",
    ["throw"] = "keyword",
    ["try"] = "keyword",
    ["type"] = "keyword",
    ["typeof"] = "keyword",
    ["ud"] = "keyword",
    ["uint"] = "keyword",
    ["until"] = "keyword",
    ["var"] = "keyword",
    ["void"] = "keyword",
    ["while"] = "keyword",
    ["yield"] = "keyword",
    ["zdef"] = "keyword",
    ["this"] = "keyword2",
    ["std"] = "keyword2",
    ["io"] = "keyword2",
    ["false"] = "literal",
    ["null"] = "literal",
    ["true"] = "literal",
  },
}

expression.patterns, expression.symbols = definition.patterns, definition.symbols

syntax.add(definition)
