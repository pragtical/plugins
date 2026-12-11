-- mod-version:3
local core = require "core"
local config = require "core.config"
local command = require "core.command"
local common = require "core.common"
local console = require "plugins.console"
local keymap = require "core.keymap"

-- This plugin requires the console plugin to work. It can be found at:
--
-- https://github.com/pragtical/console
--
-- By default, compilation uses latexmk with LuaLaTeX and previews use the
-- system's default PDF viewer. The compiler must be installed and in PATH.
-- Override these commands in your user's config file if needed:
--
-- config.plugins.texcompile = {
--   latex_command = "pdflatex",
--   view_command = "evince",
-- }
--
-- as long as the commands are in your PATH.
--
-- Options can be passed as part of the command for example like in:
--
-- latex_command = "latexmk -lualatex -interaction=nonstopmode".
-- Do not use latexmk's -c option here: it cleans files instead of compiling.
--
-- On Windows, if the commands are not in your PATH, you may use the full path
-- of the executable like, for example:
--
-- config.plugins.texcompile = {
--   latex_command = [[C:\miktex\miktex\bin\x64\pdflatex.exe]],
--   view_command = [["C:\Program Files\SumatraPDF\SumatraPDF.exe"]],
-- }
--
-- Quote executable paths containing spaces. Commands may include arguments.
-- Named documents are saved before compiling; save untitled documents first.

local default_latex_command = "latexmk -lualatex -interaction=nonstopmode"

config.plugins.texcompile = common.merge({
  enabled = true,
  latex_command = default_latex_command,
  view_command = "",
  -- The config specification used by the settings gui
  config_spec = {
    name = "Latex Compile",
    {
      label = "Latex Compiler Command",
      description = "Name or path to the latex compiler command.",
      path = "latex_command",
      type = "string",
      default = default_latex_command
    },
    {
      label = "PDF Viewer Command",
      description = "PDF viewer command. Leave empty to use the system default.",
      path = "view_command",
      type = "string",
      default = ""
    }
  }
}, config.plugins.texcompile)


local function quote_argument(value)
  if PLATFORM == "Windows" then
    return '"' .. value .. '"'
  end
  return "'" .. value:gsub("'", "'\\''") .. "'"
end


local function get_tex_filename(dv)
  local filename = dv.doc.abs_filename
  if not filename then
    core.warn("Save the TeX document before using texcompile.")
    return
  end
  if not filename:match("%.[tT][eE][xX]$") then
    core.warn("The current document is not a .tex file.")
    return
  end
  return filename
end


local function show_pdf(texfile)
  local pdffile = texfile:gsub("%.[tT][eE][xX]$", ".pdf")
  local info = system.get_file_info(pdffile)
  if not info or info.type ~= "file" then
    core.warn("PDF file not found: %s", pdffile)
    return
  end
  local pdfcmd = config.plugins.texcompile.view_command
  core.log("Opening PDF preview for %s", pdffile)
  if pdfcmd and pdfcmd ~= "" then
    system.exec(string.format("%s %s", pdfcmd, quote_argument(pdffile)))
  elseif common.open_in_system then
    common.open_in_system(pdffile)
  else
    core.warn("No PDF viewer provided in config.")
  end
end


command.add("core.docview!", {
  ["texcompile:tex-compile"] = function(dv)
    local texfile = get_tex_filename(dv)
    if not texfile then return end
    local texcmd = config.plugins.texcompile.latex_command
    if not texcmd or texcmd == "" then
      core.warn("No LaTeX compiler provided in config.")
      return
    end

    if dv.doc:is_dirty() or dv.doc.new_file then
      local ok, err = pcall(dv.doc.save, dv.doc)
      if not ok then
        core.error("Unable to save TeX document: %s", err)
        return
      end
    end

    core.log("LaTeX compiler is %s, compiling %s", texcmd, texfile)
    console.run {
      command = string.format("%s %s", texcmd, quote_argument("./" .. common.basename(texfile))),
      cwd = common.dirname(texfile),
      on_complete = function(code)
        if code ~= 0 then
          core.error("TeX compilation failed (exit code %s). See the console output.", tostring(code))
          return
        end
        core.log("TeX compilation completed.")
        show_pdf(texfile)
      end
    }
  end,

  ["texcompile:show-pdf-preview"] = function(dv)
    local texfile = get_tex_filename(dv)
    if texfile then show_pdf(texfile) end
  end
})

keymap.add { ["ctrl+shift+t"] = "texcompile:tex-compile" }
keymap.add { ["ctrl+shift+v"] = "texcompile:show-pdf-preview" }
