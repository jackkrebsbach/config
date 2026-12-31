-- VimTeX's completion, without collecting every command again each time you type a backslash.
local api, fn = vim.api, vim.fn
local base = require("blink.cmp.sources.complete_func")
local M = {}
local kept, defined = {}, {}

local function definitions(buf)
  local found = {}
  for _, line in ipairs(api.nvim_buf_get_lines(buf, 0, -1, false)) do
    for _, word in ipairs({ "ommand", "\\let", "\\def", "Declare", "glsaddkey", "ackage", "documentclass", "input", "include", "import", "subfile" }) do
      if line:find(word, 1, true) then table.insert(found, line) break end
    end
  end
  return table.concat(found, "\n")
end

for _, buf in ipairs(api.nvim_list_bufs()) do
  if vim.bo[buf].filetype == "tex" then defined[buf] = definitions(buf) end
end
api.nvim_create_autocmd({ "BufReadPost", "BufWritePost" }, { pattern = { "*.tex", "*.sty", "*.cls" }, callback = function(ev)
  local now = definitions(ev.buf)
  if now ~= defined[ev.buf] then kept, defined[ev.buf] = {}, now end
end })
api.nvim_create_autocmd("FocusGained", { callback = function() kept = {} end })

-- Inside the braces of these VimTeX lists something else.
local function tidy(response)
  local seen = {}
  for _, item in ipairs(response and response.items or {}) do
    local about = item.labelDetails
    if about and about.description then about.description = about.description:gsub("[{}]", ""):gsub("^%[%a+%] ", "") end
  end
  if response then response.items = vim.tbl_filter(function(item) local new = not seen[item.label] seen[item.label] = true return new end, response.items) end
  return response
end

local function other(line)
  if line:find("\\hyperref%s*%[[^%]]*$") then return true end
  for name in line:match("[^}]*$"):gmatch("\\(%a+)[^{\\]*{") do
    for _, kind in ipairs({ "cite", "ref", "quote", "bib", "begin", "end", "input", "include", "import", "subfile", "gls", "acr", "ac", "ackage", "lass", "heme" }) do
      if name:lower():find(kind, 1, true) then return true end
    end
  end
end

function M.new(id, config)
  local self = base.new(id, config)
  function self:get_trigger_characters() return require("tex.complete").inside() and { "{", ",", "/" } or {} end
  function self:get_completions(context, done)
    local row, col = unpack(context.cursor)
    local line = context.line:sub(1, col)
    if not line:find("\\$") or line:find("\\\\$") or other(line) then return base.get_completions(self, context, function(response) done(tidy(response)) end) end
    local key = table.concat(fn.eval("[b:vimtex.tex, len(b:vimtex.packages), vimtex#syntax#in_mathzone()]"), " ")
    if not kept[key] then
      return base.get_completions(self, context, function(response)
        tidy(response)
        kept[key] = response and vim.tbl_map(function(item) return { item.label, item.textEdit.newText, item.labelDetails, item.kind } end, response.items)
        done(response)
      end)
    end
    local at = { line = row - 1, character = col }
    local range, items = { start = at, ["end"] = at }, {}
    for i, item in ipairs(kept[key]) do
      items[i] = { label = item[1], textEdit = { range = range, newText = item[2] }, labelDetails = item[3], kind = item[4] }
    end
    done({ is_incomplete_forward = false, is_incomplete_backward = false, items = items })
  end
  return self
end

return M
