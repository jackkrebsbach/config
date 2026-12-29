-- To-dos in daily notes: "- [ ] task" until done.
local M = {}

local function items(lines)
  local found, fenced, keep = {}, false, false
  for _, line in ipairs(lines) do
    if line:find("^%s*```") then fenced = not fenced end
    local mark, text = line:match("^%s*[-*+] %[(.)%]%s*(.*)$")
    if fenced then keep = false
    elseif mark then
      keep = mark:lower() ~= "x" and text ~= ""
      if keep then table.insert(found, line) end
    elseif keep and line:find("^%s+%S") then table.insert(found, line)
    else keep = false end
  end
  return found
end

-- What was left unfinished in the last daily note before this one.
function M.unfinished(ctx)
  local path = tostring(ctx.destination_path)
  local day, last = vim.fs.basename(path), nil
  for name in vim.fs.dir(vim.fs.dirname(path)) do
    if name:find("^%d%d%d%d%-%d%d%-%d%d%.md$") and name < day and (not last or name > last) then last = name end
  end
  local open = last and items(vim.fn.readfile(vim.fs.joinpath(vim.fs.dirname(path), last))) or {}
  return #open > 0 and table.concat(open, "\n") or "- [ ] "
end

local function place(lines, task)
  local heading, at
  for row, line in ipairs(lines) do
    local title = line:match("^#+%s+(.-)%s*$")
    if title and heading then break end
    if title and title:lower():find("^to[- ]?do") then heading = row end
    if heading and line:find("^%s*[-*+] %[ %]%s*$") then return row, row, { task } end
    if heading and (line:find("^%s*[-*+] %[.%]") or at == row - 1 and line:find("^%s+%S")) then at = row end
  end
  if at then return at + 1, at, { task } end
  if heading then return heading + 1, heading + (lines[heading + 1] == "" and 1 or 0), { "", task, "" } end
  local top = 0
  if lines[1] == "---" then for row = 2, #lines do if lines[row] == "---" then top = row break end end end
  return top + 1, top, { "# To Do", "", task, "" }
end

-- Add one to today's note without leaving this file.
function M.add()
  vim.ui.input({ prompt = "To do: " }, function(text)
    if not text or not text:find("%S") then return end
    local note = require("obsidian.daily").today()
    if not note:exists() then note:write() end
    local path = tostring(note.path)
    local buf = vim.fn.bufnr("^" .. path .. "$")
    local loaded = buf > 0 and vim.api.nvim_buf_is_loaded(buf)
    local lines = loaded and vim.api.nvim_buf_get_lines(buf, 0, -1, false) or vim.fn.readfile(path)
    local first, last, new = place(lines, "- [ ] " .. vim.trim(text))
    if loaded then
      local unsaved = vim.bo[buf].modified
      vim.api.nvim_buf_set_lines(buf, first - 1, last, false, new)
      if not unsaved then vim.api.nvim_buf_call(buf, function() vim.cmd("silent write") end) end
    else
      vim.fn.writefile(vim.list_extend(vim.list_extend(vim.list_slice(lines, 1, first - 1), new), vim.list_slice(lines, last + 1)), path)
    end
    vim.notify("Added to today's to-dos")
  end)
end

return M
