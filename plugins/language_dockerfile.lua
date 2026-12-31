-- mod-version:3
local syntax = require "core.syntax"

local function nocase(word)
  return (word:gsub("%a", function(c)
    return "[" .. c:upper() .. c:lower() .. "]"
  end))
end

local instructions = {
  "ADD", "ARG", "CMD", "COPY", "ENTRYPOINT", "ENV", "EXPOSE", "FROM",
  "HEALTHCHECK", "LABEL", "MAINTAINER", "ONBUILD", "RUN", "SHELL",
  "STOPSIGNAL", "USER", "VOLUME", "WORKDIR",
}

local variables = {
  { pattern = "%${[^}]*}",    type = "keyword2" },
  { pattern = "%$[%a_][%w_]*", type = "keyword2" },
  { pattern = "%$[@#?*!$%-%d]", type = "keyword2" },
}

local string_syntax = {
  patterns = {
    { pattern = "\\[\\\"$`]", type = "string" },
    variables[1],
    variables[2],
    variables[3],
    { pattern = "[^\"$\\]+", type = "string" },
    { pattern = ".",         type = "string" },
  },
  symbols = {},
}

local patterns = {}

local function add(rule) table.insert(patterns, rule) end

-- Parser directives
for _, directive in ipairs { "syntax", "escape", "check" } do
  add {
    pattern = "^#%s*()" .. nocase(directive) .. "()%s*=.*",
    type = { "comment", "keyword2", "comment" },
  }
end

-- A "#" only starts a comment at the beginning of a line
add { pattern = "^%s*#.*", type = "comment" }

-- Instructions. These are matched at the start of a line only, so that the
-- same words used as arguments are left alone.
for _, name in ipairs(instructions) do
  if name ~= "ONBUILD" and name ~= "FROM" and name ~= "MAINTAINER" then
    add {
      pattern = "^%s*" .. nocase("ONBUILD") .. "%s+" .. nocase(name) .. "%f[^%w_%-%.]",
      type = "keyword",
    }
  end
end
add {
  pattern = "^%s*" .. nocase("HEALTHCHECK") .. "()%s+()" .. nocase("NONE") .. "%f[^%w_]",
  type = { "keyword", "normal", "literal" },
}
for _, name in ipairs(instructions) do
  add { pattern = "^%s*" .. nocase(name) .. "%f[^%w_%-%.]", type = "keyword" }
end

-- HEALTHCHECK [OPTIONS] CMD
add { pattern = "%f[%S]CMD%f[^%w_]", type = "keyword" }

-- FROM <image> AS <name>
add {
  pattern = "%f[%S][Aa][Ss]()%s+()[%w_%.%-]+()%s*$",
  type = { "keyword", "normal", "function", "normal" },
}

-- Here-documents. The rest of the opening line is not highlighted.
for _, heredoc in ipairs {
  { "EOF", "EOF" },
  { "EOT", "EOT" },
  { "[A-Z_][A-Z0-9_]*", "[A-Z_][A-Z0-9_]*" },
} do
  add {
    pattern = {
      "<<%-?[\"']?" .. heredoc[1] .. "%f[^%w_][\"']?().*",
      "^%s*" .. heredoc[2] .. "%s*$",
    },
    type = { "keyword2", "normal" },
    syntax = ".sh",
  }
end

-- Line continuation, with either of the supported escape characters
add { pattern = "[\\`]%s*$", type = "operator" }
add { pattern = "\\.",       type = "character.special" }

add { pattern = { '"', '"', '\\' }, type = "string", syntax = string_syntax }
add { pattern = { "'", "'" },       type = "string" }

for _, rule in ipairs(variables) do add(rule) end

-- Options such as --from, --mount or -y
add { pattern = "%f[%S]%-%-?%a[%w%-]*", type = "function" }
-- Keys of <key>=<value> pairs
add { pattern = "[%a_][%w_%.%-]*%f[=]", type = "keyword2" }
-- Port protocols
add { pattern = "/()[tu][cd]p%f[^%w_]", type = { "operator", "literal" } }
add { pattern = "%f[%w_%.]%d[%d%.]*%f[^%w_%.]", type = "number" }
add { pattern = "[!&|;<>=%[%]]", type = "operator" }
add { pattern = "[%a_][%w_%.%-]*", type = "symbol" }

syntax.add {
  name = "Dockerfile",
  files = {
    PATHSEP .. "[Dd]ockerfile$",
    PATHSEP .. "Dockerfile%.[%w_%.%-]+$",
    "%.[Dd]ockerfile$",
    PATHSEP .. "Containerfile$",
    PATHSEP .. "Containerfile%.[%w_%.%-]+$",
  },
  headers = "^#%s*syntax%s*=%s*docker/dockerfile",
  comment = "#",
  patterns = patterns,
  symbols = {
    ["if"] = "keyword",
    ["then"] = "keyword",
    ["elif"] = "keyword",
    ["else"] = "keyword",
    ["fi"] = "keyword",
    ["for"] = "keyword",
    ["while"] = "keyword",
    ["do"] = "keyword",
    ["done"] = "keyword",
    ["case"] = "keyword",
    ["esac"] = "keyword",
    ["true"] = "literal",
    ["false"] = "literal",
  },
}
