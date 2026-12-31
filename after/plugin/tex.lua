-- Notes' colors for .tex windows. They live in their own highlight namespace,
-- so other windows keep theirs.

local function palette()
  local t = require("phd_writing").theme()
  local light = t.paper == "#ffffff"
  return {
    bg = t.paper, fg = t.text, line = t.visual, cursor = t.menu, number = t.selection,
    -- Commands and brackets are dimmer than the text and symbols between them.
    purple = light and t.accent or "#a893dc", delim = light and t.text or "#858585",
    comment = light and "#008000" or "#6f8f63", orange = light and "#267F99" or "#67b3a3",
    pink = light and "#001080" or "#83a9c2", yellow = light and "#795E26" or "#cfc9a3",
  }
end

local tex_ns = vim.api.nvim_create_namespace("tex_colors")

local function define_tex_highlights()
  local d = palette()
  local set = function(group, opts) vim.api.nvim_set_hl(tex_ns, group, opts) end

  -- Editing surface
  set("Normal",         { fg = d.fg, bg = d.bg })
  set("NormalNC",       { fg = d.fg, bg = d.bg })
  set("WinBar",         { bg = d.bg })
  set("WinBarNC",       { bg = d.bg })
  set("SignColumn",     { bg = d.bg })
  set("EndOfBuffer",    { fg = d.bg, bg = d.bg })
  set("LineNr",         { fg = d.number, bg = d.bg })
  set("LineNrAbove",    { fg = d.number, bg = d.bg })
  set("LineNrBelow",    { fg = d.number, bg = d.bg })
  set("CursorLine",     { bg = d.cursor })
  set("CursorLineNr",   { fg = d.fg, bg = d.bg })
  set("Visual",         { bg = d.line })
  set("MatchParen",     { fg = d.pink, bg = d.line, bold = true })
  set("Comment",        { fg = d.comment, italic = true })

  -- Treesitter (LaTeX) — mapped to match the screenshot
  set("@comment",               { fg = d.comment, italic = true })
  set("@function",              { fg = d.pink })                  -- \command
  set("@function.macro",        { fg = d.pink })
  set("@keyword.import",        { fg = d.pink })                  -- \begin \end \usepackage
  set("@keyword.conditional",   { fg = d.pink })
  set("@keyword.directive",     { fg = d.pink })
  set("@operator",              { fg = d.pink })
  set("@punctuation.special",   { fg = d.pink })
  set("@module",                { fg = d.purple }) -- \section \begin
  set("@label",                 { fg = d.orange }) -- \ref / \label keys
  set("@markup.link",           { fg = d.orange })
  set("@markup.link.url",       { fg = d.orange, underline = true })
  set("@string.special.path",   { fg = d.orange })
  -- No text color here: it would paint over the commands inside the math.
  set("@markup.math.latex",     { sp = d.bg })
  set("@string",                { fg = d.yellow })
  set("@string.regexp",         { fg = d.yellow })
  set("@markup.heading",        { fg = d.fg, bold = true })
  set("@markup.heading.1",      { fg = d.fg, bold = true })
  set("@variable",              { fg = d.fg })
  set("@variable.parameter",    { fg = d.orange })
  set("@punctuation.bracket",   { fg = d.delim })
  set("@punctuation.delimiter", { fg = d.delim })
  set("@markup.italic",         { italic = true })
  set("@markup.strong",         { bold = true })

  -- VimTeX regex groups (additional_vim_regex_highlighting is enabled).
  -- Note: LaTeX commands are colored by these groups, not by treesitter.
  -- General/math commands (\hat \mathbf \ref \pm ...) stay pink:
  set("texCmd",        { fg = d.pink })
  set("texCmdRef",     { fg = d.pink })
  set("texCmdMathEnv", { fg = d.purple })
  set("texMathCmd",    { fg = d.pink })
  set("texMathOper",   { fg = d.pink })
  set("texMathSymbol", { fg = d.pink })
  -- Structural / text-formatting commands are purple ("blue"):
  set("texCmdPart",       { fg = d.purple }) -- \section \subsection ...
  set("texCmdEnv",        { fg = d.purple }) -- \begin \end
  set("texCmdItem",       { fg = d.purple }) -- \item  (overrides its link to texCmd)
  set("texCmdStyle",      { fg = d.purple })
  set("texCmdStyleBold",  { fg = d.purple }) -- \textbf
  set("texCmdStyleItal",  { fg = d.purple }) -- \textit
  set("texCmdStyleBoth",  { fg = d.purple }) -- \emph
  -- Arguments / math / structure:
  set("texEnvArgName", { fg = d.orange, }) -- {itemize}
  set("texRefArg",     { fg = d.orange })
  set("texFileArg",    { fg = d.orange })
  set("texMathZone",   { fg = d.yellow })
  set("texMathZoneX",  { fg = d.yellow })
  set("texMathDelim",  { fg = d.yellow })
  set("texComment",    { fg = d.comment, italic = true })
  set("texDelim",      { fg = d.delim })
  set("texTitleArg",   { fg = d.fg, bold = true })
  set("texPartArgTitle", { fg = d.fg, bold = true })
end

define_tex_highlights()
require("tex").setup()

local tex_group = vim.api.nvim_create_augroup("tex-colors", { clear = true })

-- Colorscheme switches reset highlights; redefine ours afterwards.
vim.api.nvim_create_autocmd("ColorScheme", {
  group = tex_group,
  callback = define_tex_highlights,
})

-- True when a quickfix/location window points at a tex file (e.g. the
-- VimTeX compile log), so it should share the tex theme. Other quickfix
-- lists (LSP references, grep in non-tex files) are left untouched.
local function qf_is_tex(win)
  local info = vim.fn.getwininfo(win)[1]
  if not info then return false end
  local list = info.loclist == 1 and vim.fn.getloclist(win) or vim.fn.getqflist()
  for _, item in ipairs(list) do
    local b = item.bufnr
    if b and b > 0 then
      if vim.bo[b].filetype == "tex" or vim.api.nvim_buf_get_name(b):match("%.tex$") then
        return true
      end
    end
  end
  return false
end

local function wants_tex_colors(win, buf)
  local ft = vim.bo[buf].filetype
  return ft == "tex" or (ft == "qf" and qf_is_tex(win))
end

vim.api.nvim_create_autocmd("User", { group = tex_group, pattern = "PhdTheme", callback = function()
  define_tex_highlights()
  if vim.bo.filetype == "tex" then require("studio").colors() end
end })

-- Attach the namespace to tex windows (and the VimTeX quickfix); restore
-- the default namespace (0) for every other buffer so the theme cannot
-- leak when a window switches to a non-tex file.
vim.api.nvim_create_autocmd({ "BufWinEnter", "BufEnter", "FileType", "WinEnter" }, {
  group = tex_group,
  callback = function(args)
    for _, win in ipairs(vim.fn.win_findbuf(args.buf)) do
      local wants = wants_tex_colors(win, args.buf)
      pcall(vim.api.nvim_win_set_hl_ns, win, wants and tex_ns or 0)
    end
  end,
})
