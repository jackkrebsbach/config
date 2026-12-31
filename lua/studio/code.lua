-- Find the cells and statements in a script or notebook.
local M = {}
local api = vim.api

local function marker(line, lang)
  if line:byte() ~= 35 then return end
  local title = line:match("^#%s?%%%%+%s*(.*)$")
  if title then return title end
  if lang == "r" then return line:match("^#+%s*(.-)%s*[-=#][-=#][-=#][-=#]+%s*$") end
end

function M.cells(buf, lang)
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  if vim.b[buf].studio_notebook then
    local found, open = {}, nil
    for row, line in ipairs(lines) do
      if open and line == open.fence then
        table.insert(found, { fence = open.row, first = open.row + 1, last = row - 1, close = row, lang = open.lang })
        open = nil
      elseif not open then
        local fence, name = line:match("^(```+){([%w_+-]+)}$")
        if fence then open = { fence = fence, row = row, lang = name } end
      end
    end
    return vim.tbl_filter(function(cell) return cell.lang ~= "raw" end, found)
  end
  local found = { { first = 1, last = #lines } }
  for row, line in ipairs(lines) do
    local title = marker(line, lang)
    if title then
      found[#found].last = row - 1
      table.insert(found, { mark = row, title = title, first = row + 1, last = #lines })
    end
  end
  return vim.tbl_filter(function(cell)
    return cell.mark or table.concat(lines, "", cell.first, cell.last):find("%S")
  end, found)
end

function M.at(cells, row)
  for _, cell in ipairs(cells) do
    if row >= (cell.fence or cell.mark or cell.first) and row <= (cell.close or cell.last) then return cell end
  end
end

-- The rows of each statement. Code that doesn't parse, like %magic, goes one
-- line at a time.
function M.statements(buf, lang, cell)
  local lines = api.nvim_buf_get_lines(buf, cell.first - 1, cell.last, false)
  local root = vim.treesitter.get_string_parser(table.concat(lines, "\n"), lang):parse()[1]:root()
  local found = {}
  local function add(first, last)
    local before = found[#found]
    if before and first <= before.last then before.last = math.max(before.last, last)
    else table.insert(found, { first = first, last = last }) end
  end
  for node in root:iter_children() do
    local first, _, last, col = node:range()
    if col == 0 and last > first then last = last - 1 end
    if node:has_error() then
      for row = first, last do
        if lines[row + 1]:find("%S") and not lines[row + 1]:find("^%s*#") then add(cell.first + row, cell.first + row) end
      end
    elseif node:named() and not node:type():find("comment") then
      add(cell.first + first, cell.first + last)
    end
  end
  return found
end

return M
