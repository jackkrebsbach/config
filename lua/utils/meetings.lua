-- Meeting notes, such as "meetings/2026-12-31 Gupta.md". Their to-dos also go to today's note.
local todos = require("utils.todos")
local M = {}

local function day_of(time) return os.date("%Y-%m-%d", time) end
local function same(a, b) return a:lower() == b:lower() end

function M.all(with, since)
  return vim.tbl_filter(function(note) return not with or same(note.with, with) end, todos.notes("meetings", "^(%d%d%d%d%-%d%d%-%d%d) (.+)%.md$", since))
end

-- Whether a daily note's to-do was ticked in the meeting note it came from, or a later one.
function M.ticked(text)
  local plain, with = todos.source(text)
  if not with then return false end
  local day = text:match("%(%[%[(%d+%-%d+%-%d+) ")
  return vim.iter(M.all(with, day)):any(function(note)
    return vim.iter(todos.read(todos.lines(note.path))):any(function(task) return task.done and task.text == plain end)
  end)
end

-- What is still open from a meeting, and which of it no daily note has yet.
function M.open(note, days)
  local open, new, seen = {}, {}, {}
  for _, day in ipairs(days) do
    if day.day >= note.day then
      day.tasks = day.tasks or todos.read(todos.lines(day.path))
      for _, task in ipairs(day.tasks) do
        local text, with = todos.source(task.text)
        if not with or same(with, note.with) then seen[text] = seen[text] == "done" and "done" or task.done and "done" or "open" end
      end
    end
  end
  for _, later in ipairs(M.all(note.with, note.day)) do
    for _, task in ipairs(todos.read(todos.lines(later.path))) do if task.done then seen[task.text] = "done" end end
  end
  for _, task in ipairs(todos.read(todos.lines(note.path))) do
    if not task.done and seen[task.text] ~= "done" then
      table.insert(open, task)
      if not seen[task.text] then table.insert(new, task) end
    end
  end
  return open, new
end

-- A meeting's to-do as it looks in other notes.
function M.linked(task, note)
  return vim.list_extend({ ("- [ ] %s ([[%s]])"):format(task.text, note.name) }, vim.list_slice(task.lines, 2))
end

-- A meeting planned ahead: tick what was finished before its day.
local function settle(note, days)
  local before
  for _, other in ipairs(M.all(note.with)) do if other.day < note.day then before = other end end
  if not before then return end
  local was, open = {}, {}
  for _, task in ipairs(todos.read(todos.lines(before.path))) do was[task.text] = not task.done end
  for _, task in ipairs((M.open(before, days))) do open[task.text] = true end
  for _, task in ipairs(todos.read(todos.lines(note.path))) do
    if not task.done and was[task.text] and not open[task.text] then
      todos.tick(note.path, task)
    end
  end
end

-- Bring today's note up to date with the meetings of the last two months.
function M.sync()
  local path, today, since = todos.today(), day_of(), day_of(os.time() - 60 * 86400)
  local days, links, tasks, taken = todos.days(since), {}, {}, {}
  for _, note in ipairs(M.all(nil, since)) do
    if note.day <= today then
      local known = vim.iter(days):any(function(day)
        return day.day >= note.day and table.concat(todos.lines(day.path), "\n"):find("[[" .. note.name .. "]]", 1, true) ~= nil
      end)
      if not known then
        settle(note, days)
        if note.day == today then table.insert(links, "- [ ] [[" .. note.name .. "]]") end
      end
      for _, task in ipairs(select(2, M.open(note, days))) do
        local key = task.text .. "\n" .. note.with:lower()
        if not taken[key] then vim.list_extend(tasks, M.linked(task, note)) end
        taken[key] = true
      end
    end
  end
  for _, task in ipairs(todos.read(todos.lines(path))) do
    if not task.done and M.ticked(task.text) then todos.tick(path, task) end
  end
  if #links + #tasks > 0 then todos.put(path, vim.list_extend(links, tasks)) end
  return path
end

function M.today() todos.open(M.sync()) end

-- "Gupta", "Gupta tomorrow", "Gupta friday", "Gupta 12/31" or "Gupta 2026-12-31"
local function parse(answer)
  local with, last = answer:match("^(.-)%s+(%S+)$")
  if not last then return answer end
  if last:find("^%d%d%d%d%-%d%d%-%d%d$") then return with, last end
  local now = os.date("*t")
  local noon = os.time({ year = now.year, month = now.month, day = now.day, hour = 12 })
  local near = ({ yesterday = -1, today = 0, tomorrow = 1 })[last:lower()]
  if near then return with, day_of(noon + near * 86400) end
  local month, date = last:match("^(%d%d?)/(%d%d?)$")
  if month then
    local time = os.time({ year = now.year, month = tonumber(month), day = tonumber(date), hour = 12 })
    local year = now.year + (time < noon - 183 * 86400 and 1 or time > noon + 183 * 86400 and -1 or 0)
    return with, day_of(os.time({ year = year, month = tonumber(month), day = tonumber(date), hour = 12 }))
  end
  for ahead = 1, 7 do
    if os.date("%A", noon + ahead * 86400):lower() == last:lower() then return with, day_of(noon + ahead * 86400) end
  end
  return answer
end

function M.people(start)
  local found = {}
  for _, note in ipairs(M.all()) do
    if vim.startswith(note.with:lower(), start:lower()) and not vim.list_contains(found, note.with) then table.insert(found, 1, note.with) end
  end
  return found
end

function M.new()
  vim.ui.input({ prompt = "Meeting with: ", completion = "customlist,v:lua.require'utils.meetings'.people" }, function(answer)
    local with, day = parse(vim.trim(answer or ""))
    with = vim.trim((with:gsub("[/\\:#^|%[%]]", "")))
    if with == "" then return end
    local today, before = day_of(), nil
    for _, note in ipairs(M.all(with)) do
      with = note.with
      -- Without a day, a meeting that is already planned comes first.
      if not day and note.day >= today then day = note.day end
      if note.day < (day or today) then before = note end
    end
    day = day or today
    local name = day .. " " .. with
    local path = todos.root("meetings") .. "/" .. name .. ".md"
    local new = not vim.uv.fs_stat(path)
    if new then
      vim.fn.mkdir(vim.fs.dirname(path), "p")
      local open = {}
      for _, task in ipairs(before and M.open(before, todos.days(before.day)) or {}) do vim.list_extend(open, task.lines) end
      local values = { title = name, open = #open > 0 and table.concat(open, "\n") or "- [ ] " }
      local text = table.concat(vim.fn.readfile(todos.root("templates/meeting.md")), "\n"):gsub("{{(%w+)}}", values)
      vim.fn.writefile(vim.split(text, "\n"), path)
    end
    if day == today then M.sync() end
    todos.open(path)
    if new and vim.fn.search("^- $", "cw") > 0 then vim.cmd("normal! $") end
  end)
end

return M
