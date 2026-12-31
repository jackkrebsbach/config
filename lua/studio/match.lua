-- Python suggestions as Positron ranks them. The score is VS Code's fuzzyScore.
local M = {}
local separators = {}
for c in ("_-. /\\'\":$<>()[]{}"):gmatch(".") do separators[c:byte()] = true end
local NONE = -math.huge

local function score(pattern, low, word)
  local wlow = word:lower()
  local n, m = math.min(#pattern, 128), math.min(#word, 128)
  if n > m then return end
  local p, wl, w = { low:byte(1, n) }, { wlow:byte(1, m) }, { word:byte(1, m) }
  local exact, first, last = { pattern:byte(1, n) }, {}, {}
  local i = 1
  for j = 1, m do if i <= n and p[i] == wl[j] then first[i] = j; i = i + 1 end end
  if i <= n then return end
  i = n
  for j = m, 1, -1 do if i >= 1 and p[i] == wl[j] then last[i] = j; i = i - 1 end end

  local function upper(j) return w[j] ~= wl[j] end
  local function separator(j) return j >= 1 and separators[wl[j]] or false end
  local total, arrow, run = { [0] = {} }, {}, { [0] = {} }
  for j = 0, m do total[0][j], run[0][j] = 0, 0 end
  local strong = false
  local function points(a, j)
    if p[a] ~= wl[j] then return NONE end
    local s, gap, same = 1, false, exact[a] == w[j]
    if j == a then s = same and 7 or 5
    elseif upper(j) and (j == 1 or not upper(j - 1)) then s, gap = same and 7 or 5, true
    elseif separator(j) and (j == 1 or not separator(j - 1)) then s = 5
    elseif separator(j - 1) then s, gap = 5, true end
    if s > 1 and a == 1 then strong = true end
    gap = gap or upper(j) or separator(j - 1)
    if a == 1 then if j > 1 then s = s - (gap and 3 or 5) end
    elseif run[a - 1][j - 1] == 0 then s = s + (gap and 2 or 0)
    else s = s + (gap and 0 or 1) end
    if j == m then s = s - (gap and 3 or 5) end
    return s
  end
  for a = 1, n do
    total[a], arrow[a], run[a] = {}, {}, {}
    for j = first[a], (last[a + 1] or m + 1) - 1 do
      local here = j <= last[a] and points(a, j) or NONE
      local diagonal = here ~= NONE and here + total[a - 1][j - 1] or NONE
      local left = j > first[a] and total[a][j - 1] + (run[a][j - 1] > 0 and -5 or 0) or NONE
      local far = j > first[a] + 1 and run[a][j - 1] > 0 and total[a][j - 2] + (run[a][j - 2] > 0 and -5 or 0) or NONE
      if far ~= NONE and far >= left and far >= diagonal then total[a][j], arrow[a][j], run[a][j] = far, 3, 0
      elseif left ~= NONE and left >= diagonal then total[a][j], arrow[a][j], run[a][j] = left, 2, 0
      else total[a][j], arrow[a][j], run[a][j] = diagonal, 1, run[a - 1][j - 1] + 1 end
    end
  end
  if not strong then return end

  local column = (last[n + 1] or m + 1) - 1
  local result, length, furthest = total[n][column], 0, nil
  for a = n, 1, -1 do
    local j = column
    while j >= 1 and arrow[a][j] ~= 1 do j = j - (arrow[a][j] == 3 and 2 or 1) end
    if length > 1 and p[a] == wl[column] and not upper(j) and length + 1 > run[a][j] then j = column end
    length = j == column and length + 1 or 1
    furthest = furthest or j
    column = j - 1
  end
  return result + (m == n and 2 or 0) - (furthest - n)
end

-- Also try the word with two neighboring letters swapped, for typos.
function M.score(word, label, swap)
  local best = score(word, word:lower(), label)
  if not swap or #word < 3 then return best end
  for i = 2, math.min(7, #word - 1) do
    local a, b = word:sub(i, i), word:sub(i + 1, i + 1)
    if a ~= b then
      local typo = word:sub(1, i - 1) .. b .. a .. word:sub(i + 2)
      local s = score(typo, typo:lower(), label)
      if s and (not best or s - 3 > best) then best = s - 3 end
    end
  end
  return best
end

-- Python or R, in a script, a notebook, the console or a note's cell.
function M.lang(buf)
  local ft = vim.bo[buf].filetype
  if ft == "python" or ft == "r" then return ft end
  if ft == "studio_input" then
    local s = require("studio.session").current()
    return s and s.lang
  end
  if ft ~= "markdown" or buf ~= vim.api.nvim_get_current_buf() then return end
  for row = vim.api.nvim_win_get_cursor(0)[1] - 1, 1, -1 do
    local line = vim.api.nvim_buf_get_lines(buf, row - 1, row, false)[1]
    if line:find("^%s*```") then return line:find("^%s*```+%s*{?py") and "python" or line:find("^%s*```+%s*{?[rR]%f[^%w]") and "r" or nil end
  end
end
function M.python(buf) return M.lang(buf) == "python" end

local function before(a, b)
  if a.vs.priority ~= b.vs.priority then return a.vs.priority > b.vs.priority end
  if a.vs.sort ~= b.vs.sort then return a.vs.sort < b.vs.sort end
  if a.label ~= b.label then return a.label < b.label end
  return (a.kind or 0) < (b.kind or 0)
end

local cached, ordered = {}, {}
local function gather(lists)
  local same = true
  for id, items in pairs(lists) do same = same and cached[id] == items end
  for id in pairs(cached) do same = same and lists[id] ~= nil end
  if same then return ordered end
  local by_text = {}
  cached, ordered = {}, {}
  for id, items in pairs(lists) do
    cached[id] = items
    for _, item in ipairs(items) do
      local live = item.source_id == "live"
      item.vs = { priority = live and 1 or 0, sort = (item.sortText or item.label):lower() }
      local text = item.insertText or item.label
      local other = by_text[text]
      -- Rank a live object's name first, but keep the server's documentation.
      if other and live ~= (other.source_id == "live") then
        local keep, rank = live and other or item, live and item or other
        keep.vs, keep.kind = rank.vs, rank.kind
        if keep ~= other then
          for i, each in ipairs(ordered) do if each == other then ordered[i] = keep break end end
          by_text[text] = keep
        end
      else
        by_text[text] = item
        table.insert(ordered, item)
      end
    end
  end
  table.sort(ordered, before)
  for i, item in ipairs(ordered) do item.vs.index = i end
  return ordered
end

local keywords = {}
for word in ("and as assert async await break case class continue def del elif else except finally for from global if import in is lambda match nonlocal not or pass raise return try while with yield True False None"):gmatch("%S+") do table.insert(keywords, word) end

function M.rank(line, col, lists)
  local all, word, found = gather(lists), line:sub(1, col):match("[%w_\128-\255]*$"), {}
  local ctx = require("blink.cmp.completion.trigger").context
  if ctx and ctx.trigger.initial_kind == "keyword" and #word < 3 then return {} end
  for _, item in ipairs(all) do
    local s = word == "" and -100 or M.score(word, item.filterText or item.label, #all <= 2000)
    if s then item.score = s table.insert(found, item) end
  end
  table.sort(found, function(a, b)
    if a.score ~= b.score then return a.score > b.score end
    return a.vs.index < b.vs.index
  end)
  return found
end

-- A syntax error elsewhere can hide every keyword from the server.
function M.keywords(items, line, col)
  local word = line:sub(1, col):match("^%s*([%a]+)$")
  if not word then return items end
  local known = {}
  for _, item in ipairs(items) do known[item.label] = true end
  for _, name in ipairs(keywords) do
    if not known[name] and name:sub(1, 1) == word:sub(1, 1) then
      table.insert(items, vim.tbl_extend("force", { label = name, kind = vim.lsp.protocol.CompletionItemKind.Keyword, sortText = "0.9999", insertTextFormat = 1 },
        items[1] and { source_id = items[1].source_id, source_name = items[1].source_name, cursor_column = items[1].cursor_column, client_id = items[1].client_id, client_name = items[1].client_name } or {}))
    end
  end
  return items
end

local function quoted(ctx)
  for _, capture in ipairs(vim.treesitter.get_captures_at_pos(ctx.bufnr, ctx.cursor[1] - 1, math.max(0, ctx.cursor[2] - 1))) do
    if capture.lang == "python" and (capture.capture:find("^string") or capture.capture:find("^comment")) then return true end
  end
  return false
end

function M.items(ctx, items)
  local manual = ctx.trigger.initial_kind == "manual"
  if not manual and ctx.trigger.initial_kind ~= "trigger_character" and quoted(ctx) then return {} end
  local kept = {}
  for _, item in ipairs(items) do
    if manual or item.source_id == "lsp" or item.source_id == "live" or item.source_id == "path" or item.source_id == "studio" then table.insert(kept, item) end
  end
  if items[1] and items[1].source_id == "lsp" and not quoted(ctx) then M.keywords(kept, ctx.line, ctx.cursor[2]) end
  return kept
end

function M.setup()
  local fuzzy = require("blink.cmp.fuzzy")
  local original = fuzzy.fuzzy
  fuzzy.fuzzy = function(line, col, lists, range)
    if vim.api.nvim_get_mode().mode:sub(1, 1) == "c" or not M.python(vim.api.nvim_get_current_buf()) then return original(line, col, lists, range) end
    return M.rank(line, col, lists)
  end
end

return M
