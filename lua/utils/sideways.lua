-- Moving stops only at what is shown, not inside a hidden link address.
local api = vim.api
local M, known = {}, {}

local function look(buf, row, line)
  local writing, parser = require("phd_writing"), vim.treesitter.get_parser(buf, "markdown")
  parser:parse({ row, row + 1 })
  return writing.visible(buf, row, line, writing.trees(parser, row, row), Snacks.image.placement.ns)
end

-- The columns of the cursor's line that can be seen, or nil if nothing is hidden.
local function shown()
  if not vim.wo.concealcursor:find("n") then return end
  local buf, row, tick = api.nvim_get_current_buf(), vim.fn.line(".") - 1, vim.b.changedtick
  if known.buf ~= buf or known.row ~= row or known.tick ~= tick then
    known = { buf = buf, row = row, tick = tick }
    local line = api.nvim_get_current_line()
    if line:find("^%s*[`~][`~][`~]") then return end
    local hidden, columns = look(buf, row, line)
    local marker = line:match("^#+%s+")
    if marker then
      if not columns then
        columns = {}
        for i = 0, #line - 1 do columns[i] = line:byte(i + 1) < 128 or line:byte(i + 1) >= 192 end
      end
      for i = 0, #marker - 1 do columns[i] = false end
    end
    known.columns = (hidden or marker) and columns
  end
  return known.columns
end

local function next_to(columns, col, by)
  local last = #api.nvim_get_current_line() - 1
  repeat col = col + by until col < 0 or col > last or columns[col]
  return col >= 0 and col <= last and col or nil
end

local function step(key, by)
  local columns = shown()
  if not columns then return vim.cmd("normal! " .. vim.v.count1 .. key) end
  local row, col = unpack(api.nvim_win_get_cursor(0))
  -- The cursor of a hidden column is drawn on the next one that is shown.
  if by > 0 and not columns[col] then col = next_to(columns, col, 1) or col end
  for _ = 1, vim.v.count1 do col = next_to(columns, col, by) or col end
  api.nvim_win_set_cursor(0, { row, col })
end

local function word(key)
  local to_end, back = key:lower():find("e") ~= nil, key:lower() == "b" or key:find("^g") ~= nil
  local columns = key:lower() == "w" and shown()
  if columns and columns[vim.fn.col(".") - 1] == false then
    api.nvim_win_set_cursor(0, { vim.fn.line("."), next_to(columns, vim.fn.col(".") - 1, 1) or vim.fn.col(".") - 1 })
  end
  for _ = 1, vim.v.count1 do
    local from = api.nvim_win_get_cursor(0)
    local at = from
    while true do
      local before = at
      vim.cmd("normal! " .. key)
      at = api.nvim_win_get_cursor(0)
      local columns = shown()
      if not columns or columns[at[2]] then break end
      -- The word can start or end with something hidden, as in _this_.
      local col = next_to(columns, at[2], to_end and -1 or 1)
      local new = col and (at[1] ~= from[1] or back and col < from[2] or not back and col > from[2])
      if new and not api.nvim_get_current_line():find("^%s", col + 1) then
        api.nvim_win_set_cursor(0, { at[1], col })
        break
      end
      if vim.deep_equal(at, before) then return api.nvim_win_set_cursor(0, from) end
    end
  end
end

-- A line with an equation keeps everything on it hidden. While typing, show all but the equation.
local source, shown_in = api.nvim_create_namespace("utils.sideways"), nil
function M.source(on)
  if shown_in and api.nvim_buf_is_valid(shown_in) then api.nvim_buf_clear_namespace(shown_in, source, 0, -1) end
  shown_in = nil
  if not on then return end
  local buf, row, line = api.nvim_get_current_buf(), vim.fn.line(".") - 1, api.nvim_get_current_line()
  local _, _, hidden, styles = look(buf, row, line)
  if not hidden then return end
  shown_in = buf
  for i = 1, #(line:match("^#+%s+") or "") do hidden[i] = "" end
  for _, mark in ipairs(api.nvim_buf_get_extmarks(buf, Snacks.image.placement.ns, { row, 0 }, { row, -1 }, { details = true })) do
    if mark[4].conceal and mark[4].end_col then for i = mark[3] + 1, mark[4].end_col do hidden[i] = nil end end
  end
  local starts = vim.str_utf_pos(line)
  for n, i in ipairs(starts) do
    if hidden[i] then
      local last = (starts[n + 1] or #line + 1) - 1
      api.nvim_buf_set_extmark(buf, source, row, i - 1, { end_col = last, conceal = line:sub(i, last), hl_group = styles[i] and styles[i][#styles[i]] or "Normal", priority = 5000 })
    end
  end
end

-- A paragraph away from the cursor is drawn without its hidden text. Find the letter that was clicked there.
local clicked
function M.click(find)
  local mouse = vim.fn.getmousepos()
  local rows, indent, shift = find(mouse)
  local first = rows and vim.fn.screenpos(mouse.winid, mouse.line, 1).row or 0
  if first == 0 then return "" end
  local n = mouse.screenrow - first + 1
  local x = mouse.wincol - 1 - vim.fn.getwininfo(mouse.winid)[1].textoff - (n > 1 and indent or 0)
  n = n - (shift or 0)
  if n > #rows then n, x = #rows, math.huge end
  clicked = nil
  for _, piece in ipairs(rows[math.max(n, 1)]) do
    clicked = piece[4] and { mouse.winid, { mouse.line, piece[4] - 1 } } or clicked
    x = x - piece[3]
    if x < 0 and clicked then break end
  end
  return clicked and "<Cmd>lua require('utils.sideways').land()<CR>" or ""
end
function M.land() api.nvim_win_set_cursor(unpack(clicked)) end

function M.attach(buf)
  for key, by in pairs({ h = -1, l = 1, ["<Left>"] = -1, ["<Right>"] = 1 }) do
    vim.keymap.set("n", key, function() step(by < 0 and "h" or "l", by) end, { buffer = buf })
  end
  -- Row by row, past hidden blank lines.
  for _, key in ipairs({ "gj", "gk" }) do
    vim.keymap.set("n", key, function()
      for _ = 1, vim.v.count1 do
        local before
        repeat
          before = vim.fn.line(".")
          vim.cmd("normal! " .. key)
          local row = vim.fn.line(".")
          local hidden = row ~= before and vim.iter(api.nvim_buf_get_extmarks(buf, -1, { row - 1, 0 }, { row - 1, 0 }, { details = true })):any(function(mark) return mark[4].conceal_lines ~= nil end)
        until not hidden
      end
    end, { buffer = buf })
  end
  for _, key in ipairs({ "w", "b", "e", "ge", "W", "B", "E", "gE" }) do vim.keymap.set("n", key, function() word(key) end, { buffer = buf }) end
end

return M
