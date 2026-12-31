-- Neovim wraps a line as if its hidden link addresses still took up room. Lay
-- out what is visible instead, and draw it over the line's own rows. Blank
-- lines around it are hidden to make up for the rows that are left over.
local M = {}
local api = vim.api
local ns = api.nvim_create_namespace("studio.flow")

local function draw_row(buf, row, col, pieces, cols)
  local text, used = {}, 0
  for _, piece in ipairs(pieces) do
    local last = text[#text]
    if last and vim.deep_equal(last[2], piece[2]) then last[1] = last[1] .. piece[1] else table.insert(text, { piece[1], piece[2] }) end
    used = used + piece[3]
  end
  table.insert(text, { (" "):rep(cols - used), "Normal" })
  api.nvim_buf_set_extmark(buf, ns, row - 1, col, { virt_text = text, virt_text_pos = "overlay", priority = 5000 })
end

-- Shorten the rows of a paragraph until it fills the ones it can't give up.
local function lay_out(wrap, pieces, cols, indent, least, most)
  local laid = wrap(pieces, cols, indent)
  for limit = cols - 1, math.floor(cols / 2), -1 do
    if #laid >= least then break end
    local shorter = wrap(pieces, limit, indent)
    if #shorter > most then break end
    laid = shorter
  end
  return laid
end

function M.draw(buf, nb)
  local win = vim.fn.bufwinid(buf)
  if win < 0 then return end
  local writing = require("phd_writing")
  local cols = api.nvim_win_get_width(win) - vim.fn.getwininfo(win)[1].textoff
  local cursor = api.nvim_win_get_cursor(win)[1]
  local inserting = api.nvim_get_current_win() == win and api.nvim_get_mode().mode:find("^[iR]") ~= nil
  local lines, trees = api.nvim_buf_get_lines(buf, 0, -1, false), nil
  local old = nb.flow or {}
  if old.cols ~= cols then old = { cols = cols, laid = {} } end
  local laid_out, hidden = {}, {}
  nb.flow = { cols = cols, laid = laid_out, hidden = hidden, rows = {}, drawn = {}, cursor = cursor, inserting = inserting, held = old.held }
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)

  local function blank(row) return lines[row] == "" and not hidden[row] and not (inserting and row == cursor) end
  for row, line in ipairs(lines) do
    if #line > cols and not nb.inside[row] and not nb.quoted[row] and not line:find("^#") and not line:find("%$[^$]+%$") then
      local editing = inserting and row == cursor
      local above, below = row > 1 and blank(row - 1), blank(row + 1)
      local room = (above and 1 or 0) + (below and 1 or 0)
      local key = room .. line
      local known = old.laid[key]
      if known == nil and not editing then
        local height = api.nvim_win_text_height(win, { start_row = row - 1, end_row = row - 1 })
        local rows, indent = height.all - height.fill, writing.hang(line)
        if not trees then
          local parser = vim.treesitter.get_parser(buf, "markdown")
          parser:parse(true)
          trees = writing.trees(parser, 0, #lines)
        end
        local pieces = rows > 1 and writing.visible(buf, row - 1, line, trees, ns)
        known = false
        if pieces then
          local laid = lay_out(writing.wrap, pieces, cols, indent, rows - room, rows)
          local starts = { 0 }
          for i = 2, rows do starts[i] = vim.fn.virtcol2col(win, row, (i - 1) * cols + indent + 1) - 1 end
          if #laid <= rows then known = { text = laid, starts = starts, indent = indent, spare = math.min(rows - #laid, room) } end
        end
      end
      if known ~= nil then laid_out[key] = known end
      -- A line being edited keeps the height it had.
      local spare = editing and nb.flow.held or known and known.spare or 0
      if row == cursor and not editing then nb.flow.held = spare end
      if known or editing then
        nb.flow.rows[row] = true
        local up = above and spare > (below and 1 or 0)
        if below and spare > 0 then hidden[row + 1] = true end
        if up then hidden[row - 1] = true end
        if known and row ~= cursor then
          local shift = up and #known.text < #known.starts and 1 or 0
          nb.flow.drawn[row] = { known.text, known.indent, shift }
          for i, col in ipairs(known.starts) do
            draw_row(buf, row, col, known.text[i - shift] or {}, cols - (i > 1 and known.indent or 0))
          end
        end
      end
    end
  end
  for row in pairs(hidden) do api.nvim_buf_set_extmark(buf, ns, row - 1, 0, { end_row = row - 1, conceal_lines = "" }) end
end

-- The cursor's line shows its own text, so redraw when it enters or leaves one.
function M.moved(buf, nb)
  local flow, row = nb.flow, api.nvim_win_get_cursor(0)[1]
  if not flow then return end
  local mode = api.nvim_get_mode().mode
  -- Step over a hidden blank line, in the direction the cursor was going.
  if mode == "n" and flow.hidden[row] and row ~= flow.cursor then
    local by, last = row > flow.cursor and 1 or -1, api.nvim_buf_line_count(buf)
    while flow.hidden[row] and row + by >= 1 and row + by <= last do row = row + by end
    vim.cmd("keepjumps normal! " .. row .. "G")
  end
  local inserting = mode:find("^[iR]") ~= nil
  if (flow.rows[row] or flow.rows[flow.cursor] or flow.hidden[row]) and (row ~= flow.cursor or inserting ~= flow.inserting) then
    return M.draw(buf, nb)
  end
  flow.cursor, flow.inserting = row, inserting
end

return M
