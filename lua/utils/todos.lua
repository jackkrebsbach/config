-- To-dos in daily notes: "- [ ] task" until done.
local M, api = {}, vim.api

function M.root(folder) return tostring(Obsidian.workspace.root) .. "/" .. folder end

-- Every to-do, with the indented lines below it.
function M.read(lines)
  local found, fenced, task = {}, false, nil
  for row, line in ipairs(lines) do
    if line:find("^%s*```") then fenced = not fenced end
    local mark, text = line:match("^%s*[-*+] %[(.)%]%s*(.-)%s*$")
    if fenced then task = nil
    elseif mark then
      task = text ~= "" and { done = mark:lower() == "x", text = text, row = row, lines = { line } } or nil
      if task then table.insert(found, task) end
    elseif task and line:find("^%s+%S") then table.insert(task.lines, line)
    else task = nil end
  end
  return found
end

-- A to-do from a meeting ends in ([[2026-12-31 Name]]).
function M.source(text)
  local plain, with = text:match("^(.-)%s*%(%[%[%d%d%d%d%-%d%d%-%d%d ([^%]|]+)%]%]%)$")
  return plain or text, with
end

-- A to-do that is only a link to a meeting.
function M.meeting(text) return text:find("^%[%[%d%d%d%d%-%d%d%-%d%d [^%]]+%]%]$") ~= nil end

function M.open(path)
  if api.nvim_buf_get_name(0) ~= path then vim.cmd("edit " .. vim.fn.fnameescape(path)) end
end

local function buffer(path)
  local buf = vim.fn.bufnr("^" .. vim.fn.escape(path, "[]*?{}\\") .. "$")
  if buf < 1 or not api.nvim_buf_is_loaded(buf) then return end
  -- It may have changed elsewhere, such as on the phone.
  if not vim.bo[buf].modified then vim.cmd("checktime " .. buf) end
  return buf
end

function M.lines(path)
  local buf = buffer(path)
  return buf and api.nvim_buf_get_lines(buf, 0, -1, false) or vim.fn.readfile(path)
end

-- Replace lines of a note, open or not. An open one with unsaved changes stays unsaved.
function M.change(path, first, last, new)
  local buf = buffer(path)
  if buf then
    local unsaved = vim.bo[buf].modified
    api.nvim_buf_set_lines(buf, first - 1, last, false, new)
    if not unsaved then api.nvim_buf_call(buf, function() vim.cmd("silent write") end) end
  else
    local lines = vim.fn.readfile(path)
    vim.fn.writefile(vim.list_extend(vim.list_extend(vim.list_slice(lines, 1, first - 1), new), vim.list_slice(lines, last + 1)), path)
  end
end

-- Notes named after a day, oldest first.
function M.notes(folder, pattern, since)
  local found = {}
  for file in vim.fs.dir(M.root(folder)) do
    local day, with = file:match(pattern)
    if day and (not since or day >= since) then
      table.insert(found, { day = day, with = with, name = file:gsub("%.md$", ""), path = M.root(folder) .. "/" .. file })
    end
  end
  table.sort(found, function(a, b) return a.name < b.name end)
  return found
end

function M.days(since) return M.notes("daily", "^(%d%d%d%d%-%d%d%-%d%d)%.md$", since) end

function M.today()
  local note = require("obsidian.daily").today()
  if not note:exists() then note:write() end
  return tostring(note.path)
end

-- What was left unfinished in the last daily note before this one.
function M.unfinished(ctx)
  local day, last = vim.fs.basename(tostring(ctx.destination_path)):sub(1, 10), nil
  for _, note in ipairs(M.days()) do if note.day < day then last = note end end
  local open = {}
  for _, task in ipairs(last and M.read(M.lines(last.path)) or {}) do
    if not task.done and not M.meeting(task.text) and not require("utils.meetings").ticked(task.text) then vim.list_extend(open, task.lines) end
  end
  return #open > 0 and table.concat(open, "\n") or "- [ ] "
end

local function place(lines, new)
  local heading, at
  for row, line in ipairs(lines) do
    local title = line:match("^#+%s+(.-)%s*$")
    if title and heading then break end
    if title and title:lower():find("^to[- ]?do") then heading = row end
    if heading and line:find("^%s*[-*+] %[ %]%s*$") then return row, row, new end
    if heading and (line:find("^%s*[-*+] %[.%]") or at == row - 1 and line:find("^%s+%S")) then at = row end
  end
  if at then return at + 1, at, new end
  local spaced = vim.list_extend({ "" }, new)
  if heading then return heading + 1, heading + (lines[heading + 1] == "" and 1 or 0), vim.list_extend(spaced, { "" }) end
  local top = 0
  if lines[1] == "---" then for row = 2, #lines do if lines[row] == "---" then top = row break end end end
  return top + 1, top, vim.list_extend(vim.list_extend({ "# To Do" }, spaced), { "" })
end

function M.tick(path, task) M.change(path, task.row, task.row, { (task.lines[1]:gsub("%[ %]", "[x]", 1)) }) end

function M.put(path, new) M.change(path, place(M.lines(path), new)) end

-- Add one to today's note without leaving this file.
function M.add()
  vim.ui.input({ prompt = "To do: " }, function(text)
    if not text or not text:find("%S") then return end
    M.put(M.today(), { "- [ ] " .. vim.trim(text) })
    vim.notify("Added to today's to-dos")
  end)
end

return M
