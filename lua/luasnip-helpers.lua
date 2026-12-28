local M = {}

local ls = require("luasnip")
local sn = ls.snippet_node
local i = ls.insert_node
local s = ls.snippet
local t = ls.text_node
local f = ls.function_node
local d = ls.dynamic_node

local tex_utils = {}
-- VimTeX only knows math in TeX buffers. In Markdown, track the delimiters
-- from the top of the note to the cursor.
local function in_markdown_math()
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  local lines = vim.api.nvim_buf_get_lines(0, 0, row, false)
  local after = lines[row]:sub(col + 1)
  lines[row] = lines[row]:sub(1, col)
  local closing = { ["$$"] = "$$", ["$"] = "$", ["\\["] = "\\]", ["\\("] = "\\)" }
  local open, price, fence
  for _, line in ipairs(lines) do
    local mark = line:match("^%s*(```+)") or line:match("^%s*(~~~+)")
    if mark and not open and (not fence or mark:sub(1, #fence) == fence) then
      fence = not fence and mark or nil
    elseif not fence then
      if line:match("^%s*$") and open == "$" then open = nil end
      local i = 1
      while i <= #line do
        local two, one = line:sub(i, i + 1), line:sub(i, i)
        local token = (closing[two] or two == "\\]" or two == "\\)") and two or one
        if open then
          if token == closing[open] then open = nil end
        elseif one == "`" then
          local ticks = line:match("^`+", i)
          local _, last = line:find(ticks, i + #ticks, true)
          token = line:sub(i, last or i + #ticks - 1)
        elseif closing[token] then
          open, price = token, line:find("^%d", i + 1)
        end
        i = i + (one == "\\" and 2 or #token)
      end
    end
  end
  -- "$5" is a price unless something closes it.
  if open == "$" and price then return after:find("$", 1, true) ~= nil end
  return open ~= nil
end

local markdown = { markdown = true, quarto = true, ["markdown.quarto"] = true }
tex_utils.in_mathzone = function() -- math context detection
  if markdown[vim.bo.filetype] then return in_markdown_math() end
  return vim.fn['vimtex#syntax#in_mathzone']() == 1
end
tex_utils.in_text = function()
  return not tex_utils.in_mathzone()
end
tex_utils.in_comment = function() -- comment detection
  return vim.fn['vimtex#syntax#in_comment']() == 1
end
tex_utils.in_env = function(name) -- generic environment detection
  local is_inside = vim.fn['vimtex#env#is_inside'](name)
  return (is_inside[1] > 0 and is_inside[2] > 0)
end
tex_utils.in_equation = function() -- equation environment detection
  return tex_utils.in_env('equation')
end
tex_utils.in_itemize = function() -- itemize environment detection
  return tex_utils.in_env('itemize')
end
tex_utils.in_tikz = function() -- TikZ picture environment detection
  return tex_utils.in_env('tikzpicture')
end

M.tex_utils = tex_utils

function M.get_visual(args, parent)
  if (#parent.snippet.env.LS_SELECT_RAW > 0) then
    return sn(nil, i(1, parent.snippet.env.LS_SELECT_RAW))
  else
    return sn(nil, i(1, ''))
  end
end

function M.line_begin_or_non_letter(line_to_cursor, matched_trigger)
  local line_begin = line_to_cursor:sub(1, -(#matched_trigger + 1)):match("^%s*$")
  local non_letter = line_to_cursor:sub( -(#matched_trigger + 1), -(#matched_trigger + 1)):match('[ :`=%{%(%["]')
  return line_begin or non_letter
end

return M
