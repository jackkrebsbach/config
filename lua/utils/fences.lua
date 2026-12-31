-- Keeps the first and last line of a notebook's cell, which look like empty rows of its card.
local api = vim.api
local M, ns, watched = {}, api.nvim_create_namespace("utils.fences"), {}
local ids = api.nvim_create_namespace("studio.cells")

local function line(buf, row) return api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or "" end
local function closes(text) return text:find("^%s*```+%s*$") end
local function opens(text) return text:find("^%s*```+%s*[^%s`]") end
local function starts(text) return text:find("^```+{[%w_+-]+}$") end
local function place(buf, id) return api.nvim_buf_get_extmark_by_id(buf, ns, id, {})[1] end

local function track(buf)
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  local known, open = { blocks = {}, count = #lines }, nil
  local cells = {}
  for _, mark in ipairs(api.nvim_buf_get_extmarks(buf, ids, 0, -1, { details = true })) do
    if not mark[4].invalid then cells[mark[2]] = mark[1] end
  end
  for i, text in ipairs(lines) do
    if text:find("```", 1, true) then
      local ticks = text:match("^%s*(```+)")
      if open and ticks and closes(text) and #ticks >= #open.ticks then
        if open.named then
          local last = api.nvim_buf_set_extmark(buf, ns, i - 1, 0, {})
          known.blocks[last] = {
            first = api.nvim_buf_set_extmark(buf, ns, open.row, 0, {}), text = text, open = lines[open.row + 1], cell = cells[open.row],
            empty = not table.concat(lines, "", open.row + 2, i - 1):find("%S"),
          }
        end
        open = nil
      elseif ticks and not open then
        open = { row = i - 1, ticks = ticks, named = opens(text) }
      end
    end
  end
  watched[buf] = known
end

-- Whether the block that starts on this row runs into the next one or off the end.
local function unclosed(buf, first)
  for _, text in ipairs(api.nvim_buf_get_lines(buf, first + 1, -1, false)) do
    if closes(text) then return false elseif opens(text) then return true end
  end
  return true
end

local function restore(buf, block, row, inserting)
  local text, count = line(buf, row), api.nvim_buf_line_count(buf)
  local before = text:match("^(.-)%s*```+$")
  if not before then
    local a, middle, c = text:match("^%s*(`*)([^`]*)(`*)$")
    if a and #a + #c > 0 then before = middle end
  end
  local after = text:match("^%s*```+%s*([^%s`].*)$")
  if not inserting then vim.cmd("undojoin") end
  if after then
    api.nvim_buf_set_lines(buf, row, row + 1, false, { block.text, after })
    if inserting then api.nvim_win_set_cursor(0, { row + 2, 0 }) end
  elseif before then
    api.nvim_buf_set_lines(buf, row, row + 1, false, before:find("%S") and { before, block.text } or { block.text })
  elseif inserting then
    api.nvim_buf_set_lines(buf, row + 1, row + 1, false, { block.text })
  elseif count >= watched[buf].count and not text:find("%S") then
    api.nvim_buf_set_lines(buf, row, row + 1, false, { block.text })
  else
    row = math.min(math.max(row, place(buf, block.first) + 1), count)
    local at = api.nvim_win_get_cursor(0)[1]
    api.nvim_buf_set_lines(buf, row, row, false, { block.text })
    if at >= row and at <= row + 1 then api.nvim_win_set_cursor(0, { row + 1, 0 }) end
  end
end

-- Whether the closing line on this row has no block to close.
local function orphan(buf, first, row)
  local open
  for i, text in ipairs(api.nvim_buf_get_lines(buf, 0, row, false)) do
    if open and closes(text) then open = nil elseif not open and i ~= first + 1 and text:find("^%s*```") then open = text end
  end
  return not open
end

-- Text typed or pasted into the opening line.
local function added(text, open)
  local a, z = 0, 0
  while a < #open and text:byte(a + 1) == open:byte(a + 1) do a = a + 1 end
  while a + z < #open and text:byte(-z - 1) == open:byte(-z - 1) do z = z + 1 end
  if a + z == #open then return text:sub(a + 1, #text - z) end
  return (text:find("`") or open:find(text, 1, true)) and "" or text
end

local function reopen(buf, block, row, inserting)
  local text, fewer = line(buf, row), api.nvim_buf_line_count(buf) < watched[buf].count
  local at, stop = text:find(block.open, 1, true)
  local cursor, lines, to = api.nvim_win_get_cursor(0), nil, nil
  if not inserting then vim.cmd("undojoin") end
  if not at and fewer then
    lines, to = { block.open, text }, { row + 1, 0 }
  elseif not at then
    text = added(text, block.open)
    lines = (inserting or text ~= "") and { block.open, text } or { block.open }
    to = { row + #lines, #text }
  else
    local before, after = text:sub(1, at - 1), text:sub(stop + 1)
    if fewer and before:find("%S") then
      lines, to = { before, block.open }, { row + 1, #before }
    elseif inserting then
      lines, to = { block.open, before .. after }, { row + 2, cursor[2] >= stop and cursor[2] - #block.open or cursor[2] }
    else
      lines, to = { block.open }, { row + 1, 0 }
      for _, piece in ipairs({ before, vim.trim(after) }) do if piece:find("%S") then table.insert(lines, piece) end end
    end
  end
  api.nvim_buf_set_lines(buf, row, row + 1, false, lines)
  row = row + vim.fn.index(lines, block.open)
  if block.cell then api.nvim_buf_set_extmark(buf, ids, row, 0, { id = block.cell, end_col = 3, invalidate = true }) end
  if cursor[1] - 1 <= row + #lines then api.nvim_win_set_cursor(0, to) end
end

local function check(buf, inserting)
  local fixed = false
  local fewer = api.nvim_buf_line_count(buf) < watched[buf].count
  for last, block in pairs(watched[buf].blocks) do
    local first, row = place(buf, block.first), place(buf, last)
    local closed = first and row >= first and closes(line(buf, row))
    local bottom = first and not (closed and row > first) and opens(line(buf, first)) and unclosed(buf, first)
    local top = not bottom and closed and starts(block.open) and not starts(line(buf, first)) and orphan(buf, first, row)
    if bottom or top then
      local tree = not fixed and vim.fn.undotree(buf)
      if tree and tree.seq_cur ~= tree.seq_last then break end
      if block.empty and fewer and not inserting and (top and not line(buf, first):find(block.open, 1, true) or bottom and line(buf, first) == block.open) then
        vim.cmd("undojoin")
        local stop = top and row + 1 or row
        if first > 0 and not line(buf, stop):find("%S") then stop = stop + 1 end
        api.nvim_buf_set_lines(buf, first, math.min(stop, api.nvim_buf_line_count(buf)), false, {})
        api.nvim_win_set_cursor(0, { math.max(first, 1), 0 })
      elseif bottom then restore(buf, block, row, inserting) else reopen(buf, block, first, inserting) end
      fixed = true
    end
  end
  return fixed
end

-- Ends the unfinished block around the cursor.
function M.close()
  local rows, at, open = api.nvim_buf_get_lines(0, 0, -1, false), vim.fn.line("."), nil
  for i, text in ipairs(rows) do
    if open and closes(text) then
      open = nil
    elseif opens(text) or not open and closes(text) then
      if i > at then break end
      open = i
    end
  end
  if not (open and opens(rows[open]) and unclosed(0, open - 1)) then return end
  local last = open
  for i = open + 1, #rows do
    if opens(rows[i]) then break end
    if rows[i]:find("%S") or i == at then last = i end
  end
  api.nvim_buf_set_lines(0, last, last, false, { rows[open]:match("^%s*```+") })
end

function M.attach(buf)
  local group = api.nvim_create_augroup("Fences" .. buf, {})
  local function on(events, callback)
    api.nvim_create_autocmd(events, { group = group, buffer = buf, nested = true, callback = callback })
  end
  local function closing()
    local row = api.nvim_win_get_cursor(0)[1] - 1
    for _, mark in ipairs(api.nvim_buf_get_extmarks(buf, ns, { row, 0 }, { row, -1 }, {})) do
      if watched[buf].blocks[mark[1]] then return row end
    end
  end
  local function opening()
    local row = api.nvim_win_get_cursor(0)[1] - 1
    for _, block in pairs(watched[buf].blocks) do
      if place(buf, block.first) == row then return row end
    end
  end
  -- Typing on the top row goes to an empty line below it.
  local function enter(row)
    if line(buf, row + 1):find("%S") then api.nvim_buf_set_lines(buf, row + 1, row + 1, false, { "" }) end
    api.nvim_win_set_cursor(0, { row + 2, 0 })
    vim.v.char = "x"
  end
  track(buf)
  on({ "TextChanged", "InsertLeave", "BufEnter" }, function(ev)
    if check(buf, false) then api.nvim_exec_autocmds("TextChanged", { buffer = buf }) end
    track(buf)
  end)
  on("InsertEnter", function()
    if check(buf, true) then
      vim.v.char = "x"
      return track(buf)
    end
    track(buf)
    local top = opening()
    if top and starts(line(buf, top)) then return enter(top) end
    local row = closing()
    if not row or not closes(line(buf, row)) then return end
    local above = line(buf, row - 1)
    if above:find("%S") then
      api.nvim_buf_set_lines(buf, row, row, false, { "" })
      row = row + 1
    end
    api.nvim_win_set_cursor(0, { row, #line(buf, row - 1) })
    vim.v.char = "x"
  end)
  on("TextChangedI", function()
    if (closing() or opening()) and check(buf, true) then
      track(buf)
      api.nvim_exec_autocmds("TextChangedI", { buffer = buf })
    end
  end)
  on("CursorMovedI", function()
    local top = opening()
    if top and starts(line(buf, top)) then
      if closes(line(buf, top + 1)) then return enter(top) end
      return api.nvim_win_set_cursor(0, { top + 1, 0 })
    end
    local row = closing()
    if row and closes(line(buf, row)) then api.nvim_win_set_cursor(0, { row + 1, 0 }) end
  end)
  on("BufWipeout", function() watched[buf] = nil end)
end

return M
