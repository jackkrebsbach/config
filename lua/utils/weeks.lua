-- Weekly notes, named after the Monday: "weekly/Week 2026-12-28.md". The lists come from
-- the week's notes and are refreshed when it is opened. Everything below them is your own.
local todos, meetings = require("utils.todos"), require("utils.meetings")
local M = {}

local function key(line)
  local task = todos.read({ line })[1]
  return task and todos.source(task.text) or line:match("%[%[([^%]|]+)") or line
end

-- Notes that were changed this week, or linked or cited in its daily and meeting notes.
local function changed(first, last, text)
  local found = {}
  for _, folder in ipairs({ "papers", "concepts", "homework", "thesis", "" }) do
    local names = {}
    for file, kind in vim.fs.dir(todos.root(folder)) do
      local name = kind == "file" and file:match("^([^.].*)%.md$")
      if name and name ~= "later" then
        local path = todos.root(folder) .. "/" .. file
        local day = os.date("%Y-%m-%d", vim.fn.getftime(path))
        local linked = text:find("%[%[[^%]|]-" .. vim.pesc(name) .. "[%]|#]") or folder == "papers" and text:find("@" .. vim.pesc(name) .. "%f[^%w]")
        if day >= first and day <= last or linked then table.insert(names, { name = name, path = path }) end
      end
    end
    table.sort(names, function(a, b) return a.name < b.name end)
    for _, note in ipairs(names) do
      -- Papers have a readable name among their aliases.
      local alias = folder == "papers" and table.concat(vim.fn.readfile(note.path, "", 12), "\n"):match('\naliases:%s*\n%s*%- "?([^"\n]+)')
      table.insert(found, "- [[" .. note.name .. (alias and "|" .. alias:gsub("[%[%]|]", "") or "") .. "]]")
    end
  end
  return found
end

local function lists(first, last)
  local done, open, met, text, state = {}, {}, {}, {}, {}
  local days = vim.tbl_filter(function(note) return note.day <= last end, todos.days(first))
  local seen = vim.tbl_filter(function(note) return note.day <= last end, meetings.all(nil, first))
  for _, note in ipairs(vim.list_extend(vim.list_slice(days), seen)) do
    local lines = todos.lines(note.path)
    table.insert(text, table.concat(lines, "\n"))
    if note.with then table.insert(met, "- [[" .. note.name .. "]]") end
    for _, task in ipairs(todos.read(lines)) do
      local plain = todos.source(task.text)
      if task.done and not state[plain] and not todos.meeting(task.text) then
        state[plain] = "done"
        table.insert(done, "- [x] " .. task.text)
      end
    end
  end
  local function add(line)
    if not state[key(line)] then table.insert(open, line) end
    state[key(line)] = state[key(line)] or "open"
  end
  for _, task in ipairs(#days > 0 and todos.read(todos.lines(days[#days].path)) or {}) do if not task.done and not todos.meeting(task.text) then add("- [ ] " .. task.text) end end
  for _, note in ipairs(seen) do
    for _, task in ipairs((meetings.open(note, days))) do add(meetings.linked(task, note)[1]) end
  end
  return { { "Done", done }, { "Still Open", open }, { "Meetings", met }, { "Papers and Notes", changed(first, last, table.concat(text, "\n")) } }, state
end

-- Lines you added to a list stay. Only what is open is made anew.
local function merge(old, first, last)
  local new, state = lists(first, last)
  local sections, title = {}, nil
  for _, line in ipairs(old) do
    local heading = line:match("^# (.-)%s*$")
    if heading then title = heading sections[title] = {} table.insert(sections, title)
    elseif title and line:find("%S") then table.insert(sections[title], line) end
  end
  local out = {}
  local function write(name, lines)
    if #lines > 0 then vim.list_extend(vim.list_extend(out, { "# " .. name, "" }), lines) table.insert(out, "") end
  end
  for _, section in ipairs(new) do
    local name, lines, has = section[1], {}, {}
    for _, line in ipairs(sections[name] or {}) do
      local task = todos.read({ line })[1]
      if not task or name ~= "Still Open" and not (name == "Done" and state[key(line)] == "open") then
        table.insert(lines, line)
        has[key(line)] = true
      end
    end
    for _, line in ipairs(section[2]) do if not has[key(line)] then table.insert(lines, line) end end
    write(name, lines)
    sections[name] = nil
  end
  for _, name in ipairs(sections) do if sections[name] then write(name, sections[name]) end end
  return out
end

-- This week, or `back` weeks ago.
function M.open(back)
  local now = os.date("*t")
  local monday = os.time(vim.tbl_extend("force", now, { hour = 12 })) - ((now.wday + 5) % 7 + 7 * back) * 86400
  local first, last = os.date("%Y-%m-%d", monday), os.date("%Y-%m-%d", monday + 6 * 86400)
  local name = "Week " .. first
  local path = todos.root("weekly") .. "/" .. name .. ".md"
  local template = table.concat(vim.fn.readfile(todos.root("templates/weekly.md")), "\n")
  local own = template:match("{{lists}}.-\n(# [^\n]+)")
  if not vim.uv.fs_stat(path) then
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local values = { title = name, lists = table.concat(merge({}, first, last), "\n") }
    vim.fn.writefile(vim.split(template:gsub("{{(%w+)}}", values), "\n"), path)
  else
    local lines, top, stop = todos.lines(path), 0, nil
    if lines[1] == "---" then for row = 2, #lines do if lines[row] == "---" then top = row break end end end
    for row = top + 1, #lines do if lines[row] == own then stop = row break end end
    local old = vim.list_slice(lines, top + 1, (stop or 0) - 1)
    local new = stop and merge(old, first, last)
    if new and not vim.deep_equal(old, new) then todos.change(path, top + 1, stop - 1, new) end
  end
  todos.open(path)
end

return M
