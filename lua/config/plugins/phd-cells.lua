-- Run fenced code in vault notes with Molten. It loads on the first run.
local api = vim.api
local fences = require("utils.fences")
-- Set before lazy.nvim installs the plugin, which needs it to register Molten.
vim.g.python3_host_prog = vim.fn.stdpath("data") .. "/phd-cells/bin/python"
local kernels = { python = "python3", py = "python3", r = "ir", julia = "julia-1.12", jl = "julia-1.12" }

local function warn(message) vim.notify(message, vim.log.levels.WARN, { title = "Cells" }) end

local known = {}
local function cells()
  local buf, tick = api.nvim_get_current_buf(), api.nvim_buf_get_changedtick(0)
  if known.buf == buf and known.tick == tick then return known.found end
  local found, open = {}, nil
  for row, line in ipairs(api.nvim_buf_get_lines(0, 0, -1, false)) do
    local fence, info = line:match("^%s*(```+)%s*(.-)%s*$")
    if not fence then fence, info = line:match("^%s*(~~~+)%s*(.-)%s*$") end
    if open and fence and info == "" and fence:sub(1, #open.fence) == open.fence then
      local lang = open.info:lower():match("^{?%.?([%w]+)")
      if kernels[lang] then table.insert(found, { first = open.row, last = row, lang = lang }) end
      open = nil
    elseif not open and fence then
      open = { fence = fence, info = info, row = row }
    end
  end
  known = { buf = buf, tick = tick, found = found }
  return found
end

local take_over
local ready, waiting = {}, {}
-- Each note has its own kernels. `kernel: name` in the properties replaces
-- the Python one.
local function find_kernel(lang)
  local name = kernels[lang]
  if name == "python3" then
    local lines = api.nvim_buf_get_lines(0, 0, 64, false)
    for i = 2, lines[1] == "---" and #lines or 0 do
      if lines[i] == "---" then break end
      name = lines[i]:match("^kernel:%s*[\"']?([^\"']-)[\"']?%s*$") or name
    end
  end
  for _, id in ipairs(vim.fn.MoltenRunningKernels(true)) do
    if id == name or id:gsub("_%d+$", "") == name then return id, name end
  end
  return nil, name
end
local function kernel(lang)
  local id, name = find_kernel(lang)
  if id then return id end
  vim.cmd("MoltenInit " .. name)
  take_over()
  id = find_kernel(lang)
  if id then ready[id], waiting[id] = nil, nil end
  return id
end

-- Output from code sent before a kernel is ready is lost, so hold the cells.
-- Marks keep their place if the note is edited meanwhile.
local marks = api.nvim_create_namespace("phd.cells")

-- Output collects below the closing fence. Molten draws it at the end of the code
-- it ran, so once the code is sent, move those marks to the fence. The text and
-- plots are taken from there and drawn as one block, in the order they ran.
local runs, blocks = {}, api.nvim_create_namespace("phd.outputs")
local function output_marks(buf)
  local ns = api.nvim_get_namespaces()["molten-extmarks"]
  return api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true }), ns
end

local function fence_row(run)
  return api.nvim_buf_get_extmark_by_id(run.buf, api.nvim_get_namespaces()["molten-extmarks"], run.last, {})[1]
end

local function on_fence(buf, row) return (api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""):find("^%s*[`~][`~][`~]") ~= nil end

-- First and last line of the code of a run.
local function lines_of(run)
  local first = api.nvim_buf_get_extmark_by_id(run.buf, marks, run.open or run.span, {})[1]
  return first + (run.open and 2 or 1), api.nvim_buf_get_extmark_by_id(run.buf, marks, run.code, {})[1] + 1
end

local function unfinished(buf, row)
  return vim.tbl_filter(function(run) return run.buf == buf and not run.output and (not row or fence_row(run) == row) end, runs)
end

local function wrap(line, cols)
  local parts = {}
  line = line:gsub("%s+$", "")
  repeat
    local part = vim.fn.strcharpart(line, 0, cols)
    if #part < #line and line:byte(#part + 1) ~= 32 then part = part:match("^(.*%S) +%S*$") or part end
    table.insert(parts, part)
    line = line:sub(#part + 1):gsub("^ ", "")
  until line == ""
  return parts
end

-- What went wrong first, then the lines of the note that led there.
local syntax = { SyntaxError = true, IndentationError = true, TabError = true }
local function explain(text, code_lines, cols)
  local name, message = text[1]:match("^%[Error%] ([%w_.]+): ?(.*)")
  if not name then return end
  if syntax[name] then message = message:gsub(" %(%d+%.py, line %d+%)$", "") end
  local frames = { syntax = syntax[name] }
  if name == "ERROR" then
    local line, what = message:match("^Error in parse%(text = input%): <text>:(%d+):%d+: (.*)")
    local code = code_lines[tonumber(line)]
    if line then name, message = "Error", what else name, message = message:match("^(Error.-): (.*)") end
    if not name then name, message = "Error", text[1]:match("ERROR: ?(.*)") end
    if code then frames = { syntax = true, { line = tonumber(line), code = vim.trim(code), whole = true } } end
  end
  local parts, lines, others, frame = wrap(name .. "  " .. message, cols), {}, 0, nil
  for i = 1, math.min(#parts, 6) do lines[i] = { { parts[i], "WritingText" } } end
  lines[1] = { { name, "WritingDangerTitle" }, { parts[1]:sub(#name + 1), "WritingText" } }
  for i = 2, #text do
    local cell, line, rest = text[i]:match("^%s*Cell In%[(%d+)%], line (%d+)(.*)")
    local code = text[i]:match("^%-+> *%d+ +(.*)") or syntax[name] and text[i]
    if cell then
      frame = { cell = cell, line = tonumber(line), within = rest:match("in ([%w_.<>]+)") }
    elseif text[i]:find("^File ") then
      frame, others = nil, others + 1
    elseif code and frame then
      frame.code = vim.trim(code)
      table.insert(frames, frame)
      frame = nil
    end
  end
  for i, each in ipairs(frames) do
    if i == 1 then table.insert(lines, { { " " } }) end
    table.insert(lines, {
      { (each.cell ~= frames[1].cell and "cell [" .. each.cell .. "], " or "") .. "line " .. each.line .. "  ", "WritingDim" }, { each.code, "WritingText" }, { each.within and "  in " .. each.within or "", "WritingDim" },
    })
  end
  table.insert(lines, { { others > 0 and others .. " more steps · Space r o" or "Full message · Space r o", "WritingDim" } })
  return lines, frames
end

-- The output as it is drawn: whole lines, with the middle of a long one left out.
local function dress(run, cols)
  local text, lines, hidden = {}, {}, 0
  for _, line in ipairs(run.text) do
    local all = ""
    for _, chunk in ipairs(line) do all = all .. chunk[1] end
    if #run.plots == 0 or all:find("%S") then table.insert(text, all) end
  end
  if #text == 0 then return {} end
  local more = text[1]:match("^↑ (%d+) More lines$")
  if more then hidden = tonumber(more) table.remove(text, 1) end
  local why
  for i, line in ipairs(text) do
    if line:find("^%[Error%]") then
      why, run.frames = explain(vim.list_slice(text, i), run.lines, cols)
      if why then text = vim.list_slice(text, 1, i - 1) end
      break
    end
  end
  run.broke = why ~= nil
  if run.gone then why = nil end
  run.failed = why ~= nil
  if #text + hidden > 20 then
    hidden = hidden + #text - 19
    text = more and vim.list_extend({ false }, vim.list_slice(text, #text - 18)) or vim.list_extend(vim.list_slice(text, 1, 13), vim.list_extend({ false }, vim.list_slice(text, #text - 5)))
  end
  for _, line in ipairs(text) do
    if not line then
      table.insert(lines, { { ("⋯ %d more lines · Space r o"):format(hidden), "WritingDim" } })
    else
      for _, part in ipairs(wrap(line, cols)) do table.insert(lines, { { part, "WritingText" } }) end
    end
  end
  return vim.list_extend(lines, why or {})
end

-- How the run went, in the corner of the code.
local function draw_state(run, cols)
  local row = run.open and api.nvim_buf_get_extmark_by_id(run.buf, marks, run.open, {})[1]
  if not row then return end
  if run.away or not on_fence(run.buf, row) then return api.nvim_buf_set_extmark(run.buf, marks, row, 0, { id = run.open }) end
  local sign, time = run.head:match("([✓✗]+) %a+ ?(.*)$")
  local text = run.edited and "edited" or run.skipped and "not run" or sign and vim.trim(sign .. " " .. time:gsub("^0%.0%d?s$", ""):gsub("(%.%d)%ds$", "%1s")) or run.head:find("Hold") and "waiting" or "● running"
  api.nvim_buf_set_extmark(run.buf, marks, row, 0, {
    id = run.open, virt_text = { { text, sign == "✗" and not run.edited and "WritingDanger" or sign and "WritingDim" or "WritingQuote" } },
    virt_text_win_col = cols - 2 - vim.fn.strdisplaywidth(text), hl_mode = "combine",
  })
  local first = not run.gone and run.frames and run.frames[1]
  for _, frame in ipairs(first and not run.fault and run.frames or {}) do
    local at = row + (frame.whole and 0 or run.blank) + frame.line
    if frame.cell == first.cell and vim.trim(api.nvim_buf_get_lines(run.buf, at, at + 1, false)[1] or "") == frame.code then
      run.wrong = { id = run.wrong and run.wrong.id, code = frame.code }
      table.insert(run.traces, { code = frame.code, id = api.nvim_buf_set_extmark(run.buf, marks, at, 0, { end_row = at + 1, invalidate = true }) })
      run.wrong.id = api.nvim_buf_set_extmark(run.buf, marks, at, 0, { id = run.wrong.id, end_row = at + 1, hl_group = "WritingFault", hl_eol = true, priority = 60, virt_text = { { "▎ ", "WritingFaultEdge" } }, virt_text_win_col = 0 })
    end
  end
  run.fault = first and true or false
end

local function draw(buf)
  local rows, cols = {}, api.nvim_win_get_width(0)
  for _, run in ipairs(runs) do
    local row = run.buf == buf and fence_row(run)
    if row then
      rows[row] = rows[row] or {}
      local lines = run.away and {} or dress(run, cols - 2)
      if run.head then draw_state(run, cols) end
      for _, line in ipairs(lines) do table.insert(rows[row], vim.list_extend({ { "▎ ", run.failed and "WritingDanger" or "WritingDim" } }, line)) end
      for _, plot in ipairs(run.away and {} or run.plots) do
        for _, line in ipairs(plot.cells or {}) do table.insert(rows[row], vim.list_extend({ { "▎ ", "WritingDim" } }, line)) end
      end
    end
  end
  api.nvim_buf_clear_namespace(buf, blocks, 0, -1)
  for row, lines in pairs(rows) do
    if #lines > 0 then
      table.insert(lines, 1, { { " " } })
      api.nvim_buf_set_extmark(buf, blocks, row, 0, { virt_lines = lines })
    end
  end
  for _, run in ipairs(runs) do
    if run.buf == buf and run.fresh and run.output then
      local row, here = fence_row(run), vim.fn.line(".")
      if api.nvim_get_current_buf() == buf and here >= lines_of(run) - 1 and here <= row + 1 then require("utils.reveal")(row + 1, #(rows[row] or {})) end
      run.fresh = not vim.iter(run.plots):all(function(plot) return plot.cells ~= nil end)
    end
  end
end

local function tick(run, sign)
  run.sign = sign or run.sign
  local row = api.nvim_buf_get_extmark_by_id(run.buf, marks, run.code, {})[1]
  api.nvim_buf_set_extmark(run.buf, marks, row, 0, {
    id = run.code, virt_text = not run.edited and { { " " .. run.sign, "MoltenVirtualText" } } or nil, hl_mode = "combine",
  })
end

local function code_in(buf, first, last)
  return table.concat(vim.tbl_filter(function(line) return line:find("%S") end, api.nvim_buf_get_lines(buf, first, last, false)), "\n")
end

-- The code of a run as it is now.
local function code_now(run)
  if run.open then return code_in(run.buf, api.nvim_buf_get_extmark_by_id(run.buf, marks, run.open, {})[1], fence_row(run)) end
  local first, _, span = unpack(api.nvim_buf_get_extmark_by_id(run.buf, marks, run.span, { details = true }))
  return span.invalid and "" or code_in(run.buf, first, span.end_row + 1)
end

-- Output goes away with its code or its closing fence. Undo brings both back.
local function deleted(run)
  local row = fence_row(run)
  if not on_fence(run.buf, row) then return true end
  if run.line then return api.nvim_buf_get_extmark_by_id(run.buf, marks, run.span, { details = true })[3].invalid or false end
  return api.nvim_buf_get_extmark_by_id(run.buf, marks, run.open, {})[1] >= row
end

-- An error goes away once the line that caused it changes, or any of the code
-- if it doesn't say which line that was.
local function fixed(run)
  if #run.traces == 0 or run.frames.syntax then return run.edited end
  return vim.iter(run.traces):any(function(trace)
    local row, _, mark = unpack(api.nvim_buf_get_extmark_by_id(run.buf, marks, trace.id, { details = true }))
    return mark.invalid or vim.trim(api.nvim_buf_get_lines(run.buf, row, row + 1, false)[1] or "") ~= trace.code
  end)
end

local function unmark(buf)
  local changed = false
  for _, run in ipairs(runs) do
    if run.buf == buf then
      local edited = code_now(run) ~= run.source
      if edited ~= run.edited then
        run.edited, changed = edited, true
        if run.line then tick(run) end
      end
      local away = deleted(run)
      if away ~= run.away then run.away, changed = away, true end
      local gone = run.broke and fixed(run) or false
      if gone ~= run.gone then
        run.gone, changed = gone, true
        if not gone then
          for _, trace in ipairs(run.traces) do api.nvim_buf_del_extmark(buf, marks, trace.id) end
          run.traces, run.fault = {}, false
        end
      end
    end
    local row = run.buf == buf and run.wrong and api.nvim_buf_get_extmark_by_id(buf, marks, run.wrong.id, {})[1]
    if row and (run.gone or vim.trim(api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or "") ~= run.wrong.code) then
      api.nvim_buf_del_extmark(buf, marks, run.wrong.id)
      run.wrong = nil
    end
  end
  if changed then draw(buf) end
end

local function forget(gone)
  local changed = {}
  runs = vim.tbl_filter(function(run)
    if not api.nvim_buf_is_valid(run.buf) then return false end
    local code, row = api.nvim_buf_get_extmark_by_id(run.buf, marks, run.code, {})[1], fence_row(run)
    if code and row and not (gone and gone(run, code + 1)) then return true end
    for _, trace in ipairs(run.traces) do api.nvim_buf_del_extmark(run.buf, marks, trace.id) end
    for _, id in ipairs({ run.code, run.open or run.span, run.wrong and run.wrong.id }) do api.nvim_buf_del_extmark(run.buf, marks, id) end
    -- Molten then deletes this output, see note_names.py.
    if run.line and row then
      api.nvim_buf_set_extmark(run.buf, api.nvim_get_namespaces()["molten-extmarks"], 0, 0, { id = run.last })
    end
    changed[run.buf] = true
    return false
  end, runs)
  for buf in pairs(changed) do draw(buf) end
end

local function collect(buf)
  forget()
  local rows, changed = {}, false
  for _, run in ipairs(unfinished(buf)) do
    local row = fence_row(run)
    rows[row] = rows[row] or { runs = {}, outputs = {} }
    table.insert(rows[row].runs, run)
  end
  if not next(rows) then return end
  local shown = {}
  for _, run in ipairs(runs) do if run.buf == buf and run.output then shown[run.output] = true end end
  local found, ns = output_marks(buf)
  for _, mark in ipairs(found) do
    local lines = mark[4].virt_text and vim.tbl_map(function(chunk) return { chunk } end, mark[4].virt_text)
    if lines and rows[mark[2]] and not shown[mark[1]] and lines[1][1][1]:find("^Out%[") then
      local header = table.remove(lines, 1)
      while #lines > 0 and not lines[#lines][1][1]:find("%S") do table.remove(lines) end
      table.insert(rows[mark[2]].outputs, {
        id = mark[1], header = header, lines = lines, count = tonumber(header[1][1]:match("%d+%]") and header[1][1]:match("%d+")) or math.huge,
        sign = header[1][1]:match("✓") or header[1][1]:match("✗"),
      })
    end
  end
  for row, here in pairs(rows) do
    -- A kernel runs its code in order, so the counts match up.
    table.sort(here.outputs, function(x, y) return x.count < y.count end)
    for i, output in ipairs(here.outputs) do
      local run = here.runs[i]
      if run and output.sign then run.output = output.id end
      if run then
        changed, run.text = true, output.lines
        run.skipped = output.sign and output.count == math.huge
        if not run.line then run.head = output.header[1][1] end
        api.nvim_buf_set_extmark(buf, ns, row, 0, { id = output.id })
        if run.line and output.sign then tick(run, run.skipped and "not run" or output.sign) end
      end
    end
  end
  if changed then draw(buf) end
end

-- Molten redraws on its own timer. Run it from here instead, to collect its text.
local timer
take_over = function()
  if timer then return end
  for _, info in ipairs(vim.fn.timer_info()) do
    if tostring(info.callback):find("MoltenTick$") then vim.fn.timer_stop(info.id) end
  end
  local idle = 0
  timer = vim.fn.timer_start(100, function()
    local buf = api.nvim_get_current_buf()
    idle = idle + 1
    if idle < 5 and #unfinished(buf) == 0 then return end
    idle = 0
    vim.fn.MoltenTick()
    collect(buf)
  end, { ["repeat"] = -1 })
  local group = api.nvim_create_augroup("PhdCellOutput", {})
  api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "WinScrolled", "BufEnter" }, {
    group = group, callback = function()
      collect(api.nvim_get_current_buf())
      unmark(api.nvim_get_current_buf())
    end,
  })
  api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, { group = group, callback = function(ev) unmark(ev.buf) end })
  -- Molten stops the kernels at ExitPre, also when unsaved changes keep Neovim open.
  api.nvim_clear_autocmds({ group = "molten", event = "ExitPre" })
  api.nvim_create_autocmd("VimLeavePre", { group = group, callback = function()
    vim.fn.timer_stop(timer)
    vim.fn.MoltenOnExitPre()
  end })
end

local function evaluate(id, code)
  local buf, fence, seen = api.nvim_get_current_buf(), code.fence - 1, {}
  -- Running code again replaces what it printed before.
  forget(function(run, row) return run.buf == buf and row >= code.first and lines_of(run) <= code.last end)
  for _, mark in ipairs((output_marks(buf))) do seen[mark[1]] = true end
  vim.fn.MoltenEvaluateRange(id, code.first, code.last)
  local span, found, ns = {}, output_marks(buf)
  for _, mark in ipairs(found) do
    local lines = mark[4].virt_text
    if not seen[mark[1]] and not lines then
      table.insert(span, mark[1])
    elseif not seen[mark[1]] and mark[2] == code.last - 1 then
      api.nvim_buf_set_extmark(buf, ns, fence, 0, { id = mark[1], virt_text = lines, virt_text_win_col = 9999 })
    end
  end
  if #span < 2 then return end
  -- Molten drops the whole cell's output once one of its lines runs.
  forget(function(run) return run.buf == buf and not run.line and fence_row(run) == fence end)
  if code.line then api.nvim_buf_set_extmark(buf, ns, fence, 0, { id = span[1], right_gravity = false }) end
  api.nvim_buf_set_extmark(buf, ns, fence, 1, { id = span[2] })
  local mark = api.nvim_buf_set_extmark(buf, marks, code.last - 1, 0, {})
  local run = { buf = buf, last = span[2], code = mark, line = code.line, text = {}, plots = {}, traces = {}, edited = false, gone = false, fresh = true }
  run.lines, run.source = vim.fn.getline(code.first, code.last), code_in(buf, code.first - (code.line and 1 or 2), code.last)
  run.blank = vim.fn.nextnonblank(code.first) - code.first
  table.insert(runs, run)
  if run.line then
    run.span = api.nvim_buf_set_extmark(buf, marks, code.first - 1, 0, { end_row = code.last - 1, end_col = #vim.fn.getline(code.last), invalidate = true })
    tick(run, "…")
  else
    run.open = api.nvim_buf_set_extmark(buf, marks, code.first - 2, 0, {})
  end
  collect(buf)
end

local function release(id)
  ready[id] = true
  local queue = waiting[id] or {}
  waiting[id] = nil
  for _, item in ipairs(queue) do
    if api.nvim_buf_is_valid(item.buf) then
      api.nvim_buf_call(item.buf, function()
        local row, _, details = unpack(api.nvim_buf_get_extmark_by_id(item.buf, marks, item.mark, { details = true }))
        api.nvim_buf_del_extmark(item.buf, marks, item.mark)
        for _, cell in ipairs(cells()) do
          if row and row >= cell.first and details.end_row < cell.last - 1 then
            evaluate(id, { first = row + 1, last = details.end_row + 1, fence = cell.last, line = item.line })
          end
        end
      end)
    end
  end
end

-- Molten can't take back code that was sent. Running it twice would shift all later output.
local function pending(id, code)
  local buf, taken = api.nvim_get_current_buf(), {}
  for _, item in ipairs(waiting[id] or {}) do
    if item.buf == buf then
      local row, _, mark = unpack(api.nvim_buf_get_extmark_by_id(buf, marks, item.mark, { details = true }))
      table.insert(taken, { row + 1, mark.end_row + 1 })
    end
  end
  for _, run in ipairs(unfinished(buf)) do table.insert(taken, { lines_of(run) }) end
  return vim.iter(taken):any(function(rows) return code.first <= rows[2] and code.last >= rows[1] end)
end

local function submit(id, code)
  if pending(id, code) then return vim.notify("Still running. Space r i stops it.", vim.log.levels.INFO, { title = "Cells", id = "cells" }) end
  if ready[id] then return evaluate(id, code) end
  if not waiting[id] then
    waiting[id] = {}
    vim.notify("Starting " .. id .. "…", vim.log.levels.INFO, { title = "Cells" })
  end
  local mark = api.nvim_buf_set_extmark(0, marks, code.first - 1, 0, { end_row = code.last - 1, end_col = #vim.fn.getline(code.last) })
  table.insert(waiting[id], { buf = api.nvim_get_current_buf(), mark = mark, line = code.line })
end

local function run(which)
  require("lazy").load({ plugins = { "molten-nvim" } })
  fences.close()
  local row, ran = vim.fn.line("."), false
  for _, cell in ipairs(cells()) do
    local here = row >= cell.first and row <= cell.last
    if (which == "all" or here or which == "above" and cell.last < row) and cell.last - cell.first > 1 then
      local id = kernel(cell.lang)
      if not id then return warn("Couldn't start the " .. cell.lang .. " kernel.") end
      submit(id, { first = cell.first + 1, last = cell.last - 1, fence = cell.last })
      ran = true
    end
  end
  if not ran then warn("No Python, R or Julia code to run here.") end
end

-- The rows of each statement in a cell. Code that doesn't parse, like %magic,
-- goes one line at a time.
local function statements(cell)
  local lines = api.nvim_buf_get_lines(0, cell.first, cell.last - 1, false)
  local lang = ({ py = "python", jl = "julia" })[cell.lang] or cell.lang
  local root = vim.treesitter.get_string_parser(table.concat(lines, "\n"), lang):parse()[1]:root()
  local found = {}
  local function add(first, last)
    local before = found[#found]
    if before and first <= before.last then before.last = math.max(before.last, last)
    else table.insert(found, { first = first, last = last, fence = cell.last, line = true }) end
  end
  for node in root:iter_children() do
    local first, _, last, col = node:range()
    if col == 0 and last > first then last = last - 1 end
    if node:has_error() then
      for row = first, last do
        if lines[row + 1]:find("%S") and not lines[row + 1]:find("^%s*#") then add(cell.first + row + 1, cell.first + row + 1) end
      end
    elseif node:named() and not node:type():find("comment") then
      add(cell.first + first + 1, cell.first + last + 1)
    end
  end
  return found
end

-- Run the statement under the cursor, or the next one, and step past it.
local function run_line()
  require("lazy").load({ plugins = { "molten-nvim" } })
  fences.close()
  local row = vim.fn.line(".")
  for _, cell in ipairs(cells()) do
    if row >= cell.first and row <= cell.last then
      local found = statements(cell)
      for i, code in ipairs(found) do
        if code.last >= row then
          local id = kernel(cell.lang)
          if not id then return warn("Couldn't start the " .. cell.lang .. " kernel.") end
          submit(id, code)
          if found[i + 1] then
            local first = found[i + 1].first
            api.nvim_win_set_cursor(0, { first, vim.fn.indent(first) })
          end
          return
        end
      end
    end
  end
  warn("No Python, R or Julia code to run here.")
end

-- Run every statement the selection touches.
local function run_selection()
  require("lazy").load({ plugins = { "molten-nvim" } })
  local first, last, ran = vim.fn.line("v"), vim.fn.line("."), false
  if first > last then first, last = last, first end
  api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)
  for _, cell in ipairs(cells()) do
    for _, code in ipairs(first <= cell.last and last >= cell.first and statements(cell) or {}) do
      if code.first <= last and code.last >= first then
        local id = kernel(cell.lang)
        if not id then return warn("Couldn't start the " .. cell.lang .. " kernel.") end
        submit(id, code)
        ran = true
      end
    end
  end
  if not ran then warn("No Python, R or Julia code to run here.") end
end

-- Take away what the cell under the cursor printed.
local function clear()
  if not package.loaded["output_window"] then return warn("Nothing has run in this note yet.") end
  local buf, row = api.nvim_get_current_buf(), vim.fn.line(".")
  for _, cell in ipairs(cells()) do
    if row >= cell.first and row <= cell.last then
      if pending(find_kernel(cell.lang), { first = cell.first + 1, last = cell.last - 1 }) then
        return vim.notify("Still running. Space r i stops it.", vim.log.levels.INFO, { title = "Cells", id = "cells" })
      end
      local mine = vim.tbl_filter(function(run) return run.buf == buf and fence_row(run) == cell.last - 1 end, runs)
      forget(function(run) return vim.tbl_contains(mine, run) end)
      for _, run in ipairs(mine) do
        api.nvim_buf_set_extmark(buf, api.nvim_get_namespaces()["molten-extmarks"], 0, 0, { id = run.last })
      end
      return vim.fn.MoltenUpdateInterface()
    end
  end
end

local function jump(by)
  local row, target = vim.fn.line("."), nil
  for _, cell in ipairs(cells()) do
    local first = cell.first + 1
    if by > 0 and first > row then target = target or first end
    if by < 0 and first < row then target = first end
  end
  if target then
    vim.cmd("normal! m'")
    api.nvim_win_set_cursor(0, { target, 0 })
  end
end

local function each_kernel(command, restart)
  if not package.loaded["output_window"] then return warn("Nothing has run in this note yet.") end
  for _, id in ipairs(vim.fn.MoltenRunningKernels(true)) do
    if restart then ready[id] = nil end
    vim.cmd(command .. " " .. id)
  end
  if restart then forget(function(run) return run.buf == api.nvim_get_current_buf() end) end
end

-- Names for completion come from the kernel, unless it is still busy.
local function setup_names()
  local path = vim.fn.stdpath("config") .. "/lua/studio/note_names.py"
  vim.fn["remote#host#RegisterPlugin"]("python3", path, { { type = "function", name = "NoteNames", sync = false, opts = vim.empty_dict() } })
  require("studio.live").stopped = function(id)
    ready[id] = nil
    vim.notify(id .. " stopped and was started again. Run the earlier cells again.", vim.log.levels.WARN, { title = "Cells" })
  end
  require("studio.live").note = function(lang)
    local id = find_kernel(lang)
    return id and ready[id] and #unfinished(api.nvim_get_current_buf()) == 0 and id
  end
end

-- Keep plots to a readable size. Snacks also puts a blank in front of the line
-- an image hangs from, which would shift the last line of code.
local function tidy_plots()
  local plots, shown, owners = require("load_snacks_nvim").snacks_api, {}, {}
  local from_file, render = plots.from_file, plots.render
  plots.from_file = function(path, opts)
    local id = from_file(path, opts)
    opts.opts.max_height, opts.opts.max_width = 18, api.nvim_win_get_width(0) - 2
    shown[id] = opts
    local run = not owners[id] and unfinished(opts.buffer, opts.y - 1)[1]
    if run then
      owners[id] = { run = run, plot = {} }
      table.insert(run.plots, owners[id].plot)
    end
    return id
  end
  local function show(id, file)
    local opts = shown[id]
    if not opts.placement then opts.placement = Snacks.image.placement.new(opts.buffer, file, opts.opts) end
    render(id)
    local plot, owner = opts.placement, owners[id]
    plot._render = function(self, extmarks)
      if owner and owner.run.buf == self.buf then
        for _, mark in ipairs(extmarks) do owner.plot.cells = mark.virt_lines or owner.plot.cells end
        return vim.schedule(function() draw(self.buf) end)
      end
      for _, mark in ipairs(extmarks) do
        if mark.virt_lines then mark.virt_text = nil end
      end
      Snacks.image.placement._render(self, extmarks)
    end
    if plot:ready() then
      plot._state = nil
      plot:update()
    end
  end
  -- On the dark page a plot is shown in its dark version.
  plots.render = function(id)
    local writing, session = require("phd_writing"), require("studio.session")
    if writing.theme().paper == "#ffffff" or not id:find("%.png$") then return show(id, id) end
    vim.system({ session.python, session.bridge, "night", writing.night[1], writing.night[2], id }, {}, vim.schedule_wrap(function()
      show(id, (id:gsub("png$", "night.png")))
    end))
  end
  api.nvim_create_autocmd("User", { pattern = "PhdTheme", callback = function()
    for id, opts in pairs(shown) do
      if opts.placement then
        opts.placement:close()
        opts.placement = nil
        plots.render(id)
      end
    end
  end })
end

-- Completion and hover inside a cell. Otter passes each language's code to its
-- own server. It has to start again when a note gains a language.
local servers = { r = true, python = true }
local function r_cells(buf)
  local found = {}
  for _, cell in ipairs(api.nvim_buf_call(buf, cells)) do
    if cell.lang == "r" then table.insert(found, { first = cell.first + 1, lines = api.nvim_buf_get_lines(buf, cell.first, cell.last - 1, false) }) end
  end
  return found
end
local function complete(buf)
  local row, lang = vim.fn.line("."), nil
  for _, cell in ipairs(cells()) do
    if row >= cell.first and row <= cell.last and table.concat(api.nvim_buf_get_lines(buf, cell.first, cell.last - 1, false)):find("%S") then
      lang = ({ py = "python" })[cell.lang] or cell.lang
    end
  end
  if not servers[lang] then return end
  if lang == "r" then require("studio.names").watch(buf, r_cells) end
  local otter = require("otter")
  local raft = require("otter.keeper").rafts[buf]
  if not raft or not raft.buffers[lang] then
    otter.activate(vim.tbl_keys(servers), true, true)
    for _, namespace in pairs(require("otter.keeper").rafts[buf].diagnostics_namespaces) do require("studio.pyrefly").show(namespace) end
    return
  end
  -- Reloading the note detaches it, and leaves Otter with the text from before.
  local id, parser = raft.otterls.client_id, vim.treesitter.get_parser(buf)
  if raft.parser ~= parser then
    raft.parser, raft.last_changetick = parser, nil
    require("otter.keeper").sync_raft(buf)
  end
  if id and not vim.lsp.buf_is_attached(buf, id) then vim.lsp.buf_attach_client(buf, id) end
end

-- Suggest only names that start like the typed word.
local function tidy(ctx, items)
  if vim.bo[ctx.bufnr].filetype ~= "markdown" then return items end
  local lang
  for _, cell in ipairs(cells()) do
    if ctx.cursor[1] > cell.first and ctx.cursor[1] < cell.last then lang = cell.lang end
  end
  if not lang or lang == "py" or lang == "python" then return items end
  if lang == "r" then
    local buffers = {}
    for _, client in ipairs(vim.lsp.get_clients({ name = "phd_r" })) do vim.list_extend(buffers, vim.tbl_keys(client.attached_buffers)) end
    return require("studio.r_menu").items(ctx, items, buffers, true)
  end
  local start = ctx.line:sub(1, ctx.cursor[2]):match("([%w_]*)$"):sub(1, 1):lower()
  return vim.tbl_filter(function(item) return item.source_id ~= "lsp" or item.label:sub(1, #start):lower() == start end, items)
end

-- Only for the code Otter takes out of notes, not for other R or Python files.
local function setup_servers()
  require("otter").setup({ lsp = { diagnostic_update_events = { "InsertLeave", "TextChanged", "BufWritePost" } } })
  -- Otter fails on suggestions whose data is a string, as Pyrefly's are.
  local handlers = require("otter.lsp.handlers")
  local resolve = handlers["completionItem/resolve"]
  handlers["completionItem/resolve"] = function(err, response, ctx)
    if type(ctx.params.data) ~= "table" then ctx.params.data = nil end
    return resolve(err, response, ctx)
  end
  local function root(buf, on_dir)
    local name = api.nvim_buf_get_name(buf)
    if name:find(".otter.", 1, true) then on_dir(vim.fs.dirname(name)) end
  end
  vim.lsp.config("phd_r", {
    cmd = { "R", "--no-echo", "-e", "languageserver::run()" }, filetypes = { "r" }, root_dir = root,
    settings = { r = { lsp = { diagnostics = false } } },
  })
  vim.lsp.config("phd_python", {
    cmd = require("studio.pyrefly").cmd, handlers = require("studio.pyrefly").handlers,
    filetypes = { "python" }, root_dir = root,
    settings = require("studio.pyrefly").settings(vim.g.python3_host_prog),
    before_init = function(params, config) params.initializationOptions = config.settings.python end,
  })
  vim.lsp.enable({ "phd_r", "phd_python" })
  require("studio.r_menu").setup()
  local sources = require("blink.cmp.config").sources
  local transform = sources.transform_items
  sources.transform_items = function(ctx, items) return tidy(ctx, transform(ctx, items)) end
end

-- Below the cell the cursor is in, or else below its line.
local function new_cell(lang)
  fences.close()
  local at = vim.fn.line(".")
  for _, cell in ipairs(cells()) do if at >= cell.first and at <= cell.last then at = cell.last end end
  if vim.fn.getline(1) == "---" then at = math.max(at, vim.fn.search("\\%>1l^---$", "nw")) end
  local lines = { "```{" .. lang .. "}", "", "```" }
  local gap = vim.fn.getline(at):find("%S") and 1 or 0
  if gap == 1 then table.insert(lines, 1, "") end
  if vim.fn.getline(at + 1):find("%S") then table.insert(lines, "") end
  api.nvim_buf_set_lines(0, at, at, false, lines)
  api.nvim_win_set_cursor(0, { at + gap + 2, 0 })
  vim.cmd("startinsert")
end

local rest = assert(vim.uv.new_timer())
local function attach(buf)
  local function map(lhs, action, desc) vim.keymap.set({ "n", "x" }, lhs, action, { buffer = buf, desc = desc }) end
  map("<leader>rr", function() run("here") end, "Run cell")
  map("<leader>rl", run_line, "Run line and move to the next")
  vim.keymap.set({ "n", "i" }, "<D-CR>", run_line, { buffer = buf, desc = "Run line and move to the next" })
  vim.keymap.set({ "n", "i" }, "<D-S-CR>", function() run("here") end, { buffer = buf, desc = "Run cell" })
  vim.keymap.set("x", "<D-CR>", run_selection, { buffer = buf, desc = "Run selection" })
  vim.keymap.set("x", "<leader>rl", run_selection, { buffer = buf, desc = "Run selection" })
  map("<leader>cp", function() new_cell("python") end, "New Python cell")
  map("<leader>cr", function() new_cell("r") end, "New R cell")
  map("<leader>ra", function() run("all") end, "Run all cells")
  map("<leader>ru", function() run("above") end, "Run cells up to here")
  map("<leader>ri", function() each_kernel("MoltenInterrupt") end, "Interrupt cells")
  map("<leader>rx", function() each_kernel("MoltenRestart!", true) end, "Restart kernels and clear output")
  map("<leader>re", clear, "Erase cell output")
  map("<leader>ro", function()
    if not package.loaded["output_window"] then return warn("Nothing has run in this note yet.") end
    -- The output of single lines belongs to the closing fence.
    local at, ns = api.nvim_win_get_cursor(0), api.nvim_get_namespaces()["molten-extmarks"]
    local others = {}
    for _, cell in ipairs(cells()) do
      local here = vim.tbl_filter(function(run) return run.line and run.buf == buf and fence_row(run) == cell.last - 1 end, at[1] >= cell.first and at[1] <= cell.last and runs or {})
      local mine = vim.iter(here):find(function(run)
        local first, last = lines_of(run)
        return at[1] >= first and at[1] <= last
      end)
      for _, run in ipairs(mine and here or {}) do
        if run ~= mine then
          table.insert(others, run)
          api.nvim_buf_set_extmark(buf, ns, cell.last - 1, 0, { id = run.last })
        end
      end
      if #here > 0 then
        api.nvim_win_set_cursor(0, { cell.last, 0 })
        vim.fn.MoltenOnCursorMoved()
      end
    end
    vim.cmd("noautocmd MoltenEnterOutput")
    vim.cmd("noautocmd MoltenEnterOutput")
    for _, run in ipairs(others) do api.nvim_buf_set_extmark(buf, ns, fence_row(run), 1, { id = run.last }) end
    if api.nvim_get_current_buf() == buf then return api.nvim_win_set_cursor(0, at) end
    api.nvim_create_autocmd("WinClosed", { pattern = tostring(api.nvim_get_current_win()), once = true, callback = vim.schedule_wrap(function()
      if api.nvim_get_current_buf() == buf then api.nvim_win_set_cursor(0, at) end
    end) })
    for _, key in ipairs({ "q", "<Esc>", "<leader>ro" }) do vim.keymap.set("n", key, "<cmd>close<CR>", { buffer = true, nowait = true }) end
  end, "Open cell output")
  -- Starting Otter takes a moment, so not while scrolling past a cell.
  api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI" }, {
    group = api.nvim_create_augroup("PhdCells" .. buf, {}), buffer = buf, callback = function()
      rest:start(150, 0, vim.schedule_wrap(function() if api.nvim_get_current_buf() == buf then complete(buf) end end))
    end,
  })
  map("]r", function() jump(1) end, "Next cell")
  map("[r", function() jump(-1) end, "Previous cell")
end

return { {
  "jmbuhr/otter.nvim",
  commit = "0c8ee9b",
  lazy = true,
  config = setup_servers,
}, {
  "benlubas/molten-nvim",
  -- The last release can't draw plots with Snacks.
  commit = "bedea63",
  lazy = true,
  build = ":UpdateRemotePlugins",
  init = function()
    vim.g.molten_image_provider = "snacks.nvim"
    vim.env.R_PROFILE = vim.fn.stdpath("config") .. "/lua/studio/plots.R"
    vim.g.molten_auto_open_output = false
    vim.g.molten_virt_text_output = true
    vim.g.molten_virt_text_max_lines = 1000
    vim.g.molten_virt_text_truncate = "top"
    vim.g.molten_output_win_border = "rounded"
    vim.g.molten_output_win_style = "minimal"
    local group = api.nvim_create_augroup("PhdCells", {})
    api.nvim_create_autocmd("User", {
      pattern = "MoltenKernelReady", group = group,
      callback = function(ev) vim.schedule(function() release(ev.data.kernel_id) end) end,
    })
    api.nvim_create_autocmd("User", {
      pattern = "ObsidianNoteEnter", group = group,
      callback = function(ev)
        if Obsidian and Obsidian.workspace.name == "phd" and vim.bo[ev.buf].filetype == "markdown" then attach(ev.buf) end
      end,
    })
  end,
  config = function() tidy_plots() setup_names() end,
} }
