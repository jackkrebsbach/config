-- Edit .ipynb files as notes, with each code cell's output below it.
local M = { open = {} }
local api = vim.api
local session, code, images = require("studio.session"), require("studio.code"), require("studio.images")
local flow = require("studio.flow")
local ids = api.nvim_create_namespace("studio.cells")
local boxes = api.nvim_create_namespace("studio.boxes")
local outs = api.nvim_create_namespace("studio.outputs")
local rule = "<!-- cell -->"
local rows_shown, tail_shown = 20, 6
local margin, pad = "   ", "  "
local hint = "Space r o"

local function bridge(args, stdin)
  local result = vim.system(vim.list_extend({ session.python, session.bridge }, args), { text = true, stdin = stdin }):wait()
  if result.code ~= 0 then error(result.stderr:match("([^\n]+)\n*$"), 0) end
  return vim.json.decode(result.stdout, { luanil = { object = true, array = true } })
end

-- The buffer as a list of notebook cells.
local function parse(buf)
  local lines, found, open, prose, forced = api.nvim_buf_get_lines(buf, 0, -1, false), {}, nil, {}, false
  local function flush()
    local source = table.concat(prose, "\n"):gsub("^[\n]+", ""):gsub("\n+$", "")
    if source:find("%S") or forced then table.insert(found, { type = "markdown", source = source }) end
    prose, forced = {}, false
  end
  for row, line in ipairs(lines) do
    if open then
      if line == open.fence then
        table.insert(found, { type = open.lang == "raw" and "raw" or "code", source = table.concat(lines, "\n", open.row + 1, row - 1), row = open.row, close = row })
        open = nil
      end
    else
      local fence, lang = line:match("^(```+){([%w_+-]+)}$")
      if fence then
        flush()
        open = { fence = fence, lang = lang, row = row }
      elseif line == rule then
        flush()
        forced = true
      else
        table.insert(prose, line)
      end
    end
  end
  if open then vim.list_extend(prose, lines, open.row) end
  flush()
  return found
end

local function chunks(line)
  local text, marks = session.plain((line:gsub("\r+$", ""):match("[^\r]*$")))
  local out, at = {}, 0
  for _, mark in ipairs(marks) do
    table.insert(out, { text:sub(at + 1, mark[1]), "StudioText" })
    table.insert(out, { text:sub(mark[1] + 1, mark[2]), mark[3] })
    at = mark[2]
  end
  table.insert(out, { text:sub(at + 1), "StudioText" })
  return out
end

-- The header stands out from the numbers and the row names step back.
local function table_rows(text, kind)
  local out, wide = {}, 0
  local first = kind == "r" and #text[1]:match("^%s*")
  for i, line in ipairs(text) do
    local names = first and first or #line:match("^%S*.-%s%s") or 0
    wide = math.max(wide, vim.fn.strdisplaywidth(line))
    if i == 1 then out[i] = { { line, "StudioHead" } }
    elseif line:find("^%[%d+ rows x") then out[i] = { { line, "StudioHint" } }
    else out[i] = { { line:sub(1, names), "StudioHint" }, { line:sub(names + 1), "StudioText" } } end
  end
  table.insert(out, 2, { { ("─"):rep(wide), "StudioRule" } })
  return out
end

-- The message, then the user's own lines that led to it.
local function error_rows(error)
  local message = vim.split(error.message, "\n")
  local out = { { { error.name .. " ", "StudioFail" }, { " " .. message[1], "StudioText" } } }
  for i = 2, math.min(#message, 6) do table.insert(out, { { message[i], "StudioText" } }) end
  if #error.frames > 0 then table.insert(out, { { " " } }) end
  for i, frame in ipairs(error.frames) do
    if i <= 3 or i > #error.frames - 3 then
      local where = (frame.cell ~= error.frames[1].cell and "cell [" .. frame.cell .. "], " or "") .. "line " .. frame.line
      table.insert(out, { { where .. "  ", "StudioHint" }, { frame.code, "StudioText" }, { frame.within and "  in " .. frame.within or "", "StudioHint" } })
    elseif i == 4 then table.insert(out, { { ("⋯ %d more"):format(#error.frames - 6), "StudioHint" } }) end
  end
  table.insert(out, { { (error.more > 0 and ("%d more step%s · "):format(error.more, error.more > 1 and "s" or "") or "Full message · ") .. hint, "StudioHint" } })
  return out
end

local function kept(cell)
  return vim.tbl_filter(function(output) return not (cell.gone and output.kind == "error") end, cell.outputs or {})
end

-- While code runs again, its plots from before keep their place.
local function current(cell)
  return vim.list_extend(kept(cell), vim.tbl_filter(function(output) return output.kind == "image" and output.rows end, cell.old or {}))
end

-- Single lines that ran are kept in cell.steps. A short result fits beside its
-- line, and anything else goes below the cell.
local function sort_out(step)
  local all, text, rest, picture, failed = current(step), {}, {}, step.drew, false
  for _, output in ipairs(all) do
    if output.kind == "text" and not output.table then table.insert(text, output.text) else table.insert(rest, output) end
    picture, failed = picture or output.kind == "image", failed or output.kind == "error"
  end
  text = vim.trim(session.plain(table.concat(text)))
  local object = (text:find("^%[?<") or picture and text:find("^Text%(")) and not text:find("\n")
  local long = text:find("\n") or vim.fn.strwidth(text) > 60 or object and not picture and (step.finished or step.clear)
  step.failed = failed
  if failed or long then step.below, step.beside = all, "" else step.below, step.beside = rest, object and "" or text end
end

-- What is below a cell: the output of its single lines, or of the whole cell.
local function shown(cell)
  local groups = {}
  for _, step in ipairs(cell.steps or {}) do
    if not step.away and #step.below > 0 then table.insert(groups, step.below) end
  end
  if #groups > 0 then return groups, true end
  return { current(cell) }, false
end

local function draw_output(buf, id)
  local cell = M.open[buf].cells[id]
  local lines, text = {}, {}
  local function flush(kind)
    while #text > 0 and not text[#text]:find("%S") do table.remove(text) end
    local rows = kind and #text > 1 and table_rows(text, kind) or vim.iter(ipairs(text)):map(function(_, line) return chunks(line) end):totable()
    if #rows <= rows_shown then vim.list_extend(lines, rows) else
      -- The end matters most in a long run, so fold the middle.
      local head = rows_shown - tail_shown - 1
      for i = 1, head do
        local fade = i - head + 3
        table.insert(lines, fade > 0 and vim.tbl_map(function(chunk) return { chunk[1], "StudioFade" .. fade } end, rows[i]) or rows[i])
      end
      table.insert(lines, { { ("⋯ %d more lines · %s"):format(#rows - head - tail_shown, hint), "StudioHint" } })
      vim.list_extend(lines, rows, #rows - tail_shown + 1)
    end
    text = {}
  end
  local function add(output)
    if output.kind == "image" then
      flush()
      for _, line in ipairs(output.rows or {}) do table.insert(lines, vim.list_extend({}, line)) end
    elseif output.error then
      flush()
      for _, frame in ipairs(output.error.frames) do frame.code = frame.code or vim.trim(vim.split(cell.source or "", "\n")[frame.line] or "") end
      vim.list_extend(lines, error_rows(output.error))
    elseif output.table then
      flush()
      text = vim.split(output.text, "\n")
      flush(output.table)
    elseif output.text ~= "" then
      if output.stream and #text > 0 and text.stream then
        local more = vim.split(output.text, "\n")
        text[#text] = text[#text] .. table.remove(more, 1)
        vim.list_extend(text, more)
      else
        vim.list_extend(text, vim.split(output.text, "\n"))
      end
      text.stream = output.stream
    end
  end
  for _, outputs in ipairs((shown(cell))) do
    local first = #lines + 1
    for _, output in ipairs(outputs) do add(output) end
    flush()
    local failed = vim.iter(outputs):any(function(output) return output.kind == "error" end)
    for i = first, #lines do table.insert(lines[i], 1, { margin .. "▎ ", failed and "StudioRed" or "StudioHint" }) end
  end
  if #lines > 0 then table.insert(lines, 1, { { " " } }) end
  cell.lines = lines
  if not cell.drawn then return end
  local row = api.nvim_buf_get_extmark_by_id(buf, outs, id, {})[1]
  api.nvim_buf_set_extmark(buf, outs, row, 0, { id = id, virt_lines = lines, virt_lines_leftcol = true })
  cell.drawn = lines
end

local function all_outputs(cell)
  local found = vim.list_extend({}, cell.outputs or {})
  for _, step in ipairs(cell.steps or {}) do vim.list_extend(found, step.outputs) end
  return found
end

local function close(outputs)
  for _, output in ipairs(outputs or {}) do
    if output.placed then output.placed:close() end
    if output.before then close({ output.before }) end
  end
end

local function show_images(buf, id)
  local cell = M.open[buf].cells[id]
  for _, output in ipairs(all_outputs(cell)) do
    if output.kind == "image" and not output.placed then
      local win = vim.fn.bufwinid(buf)
      local wide = win > 0 and api.nvim_win_get_width(win) or 90
      output.placed = images.place(images.themed(output), wide - 8, rows_shown, function(rows)
        output.rows = rows
        if M.open[buf] and M.open[buf].cells[id] == cell then draw_output(buf, id) end
        close({ output.before })
        output.before = nil
        if cell.fresh and M.open[buf] then
          cell.fresh = nil
          M.reveal(buf, id)
        end
      end, 1)
    end
  end
end

-- Fit the plots again after the window changes width.
function M.refit(buf)
  local win, nb = vim.fn.bufwinid(buf), M.open[buf]
  if win < 0 or not nb or nb.width == api.nvim_win_get_width(win) then return end
  M.replace_images(buf)
  M.decorate(buf)
end

-- Plots that came with the file get their dark version first.
local function show_plots(buf)
  local nb, missing = M.open[buf], {}
  local function show() for id in pairs(nb.cells) do show_images(buf, id) end end
  for _, cell in pairs(nb.cells) do
    for _, output in ipairs(all_outputs(cell)) do
      if output.kind == "image" and not output.night and output.path:find("%.png$") then missing[output.path] = output end
    end
  end
  if not next(missing) or require("phd_writing").theme().paper == "#ffffff" then return show() end
  local args = vim.list_extend({ session.python, session.bridge, "night" }, require("phd_writing").night)
  vim.system(vim.list_extend(args, vim.tbl_keys(missing)), {}, vim.schedule_wrap(function()
    for path, output in pairs(missing) do output.night = path:gsub("png$", "night.png") end
    if M.open[buf] == nb then show() end
  end))
end

function M.replace_images(buf)
  local nb = M.open[buf]
  nb.width = api.nvim_win_get_width(vim.fn.bufwinid(buf))
  for _, cell in pairs(nb.cells) do
    for _, output in ipairs(all_outputs(cell)) do
      if output.placed then output.placed:close() output.placed = nil end
    end
  end
  show_plots(buf)
end

local function drop(cell)
  close(cell.outputs)
  close(cell.old)
  cell.outputs, cell.old = {}, nil
end

-- Headings in the vault title's font, each level a different size. The text
-- itself comes back on the cursor's line.
local titles = api.nvim_create_namespace("studio.titles")
local levels = { { size = 2.1, rows = 2 }, { size = 1.65, rows = 2 }, { size = 1.25, rows = 1 } }
local drawn = {}
local font = vim.fn.expand("~/Library/Fonts/Inter-Bold.ttf")
local chips, faults, traces = api.nvim_create_namespace("studio.chips"), api.nvim_create_namespace("studio.faults"), api.nvim_create_namespace("studio.traces")
local steps, step_faults, ticks = api.nvim_create_namespace("studio.steps"), api.nvim_create_namespace("studio.step_faults"), api.nvim_create_namespace("studio.ticks")
local compare

local function title_image(text, level)
  text = text:gsub("[`*]", ""):gsub("%[(.-)%]%(.-%)", "%1")
  if text:find("[%c\\$@]") or text:gsub("\226\128.", ""):find("[\208-\255]") or not Snacks.image.terminal.env().placeholders then return end
  local theme, cell = require("phd_writing").theme(), Snacks.image.terminal.size()
  local w, h = cell.cell_width * 2, cell.cell_height * 2
  local points = ("%.1f"):format(16 * level.size * w / 9.6)
  local key = table.concat({ text, points, w, h, theme.paper, theme.text }, "\n")
  if drawn[key] then return drawn[key] end
  local title = {}
  drawn[key] = title
  local cache = vim.fn.stdpath("cache") .. "/phd-writing"
  local file = cache .. "/" .. vim.fn.sha256("title" .. key) .. ".png"
  local later = false
  local function place()
    title.width = math.floor(Snacks.image.util.dim(file).width / w + 0.5)
    title.image = images.place(file, title.width, level.rows, function(rows)
      title.rows = rows
      if later then vim.schedule(function() for buf in pairs(M.open) do M.draw_titles(buf) end end) end
    end, nil, true)
  end
  if vim.uv.fs_stat(file) then
    place()
    later = true
    return title
  end
  later = true
  vim.fn.mkdir(cache, "p", 448)
  local temp = file .. "." .. vim.uv.hrtime() .. ".png"
  vim.system({
    "magick", "-background", theme.paper, "-fill", theme.text, "-font", font, "-pointsize", points, "-kerning", tostring(-points / 60),
    "label:" .. text:gsub("%%", "%%%%"), "-gravity", "West", "-extent", ("%%[fx:ceil(w/%f)*%f]x%d"):format(w, w, math.floor(h * level.rows + 0.5)), "-depth", "8", temp,
  }, {}, vim.schedule_wrap(function(result)
    if result.code == 0 and vim.uv.fs_rename(temp, file) then place() end
  end))
  return title
end

function M.draw_titles(buf)
  local win = vim.fn.bufwinid(buf)
  if win < 0 then return end
  local width, cursor = M.open[buf].edge, api.nvim_win_get_cursor(win)[1]
  api.nvim_buf_clear_namespace(buf, titles, 0, -1)
  for _, head in ipairs(M.open[buf].heads) do
    local level, row, above, below = levels[head.level], head.row - 1, {}, {}
    if head.level == 2 and head.divider then
      -- Widen the line between the cells instead of adding a second one.
      api.nvim_buf_set_extmark(buf, titles, head.divider - 1, 0, { virt_text = { { ("─"):rep(width), "StudioRule" } }, virt_text_pos = "overlay", priority = 5000 })
      above = { { { " " } } }
    elseif head.level == 2 then above = { { { ("─"):rep(width), "StudioRule" } }, { { " " } } } elseif head.level == 3 then above = { { { " " } } } end
    local title = level and title_image(head.text, level)
    local shown = title and title.rows and title.width <= width
    -- Keep the second row free while the picture is being made.
    if (shown or title and not title.rows) and level.rows == 2 then below = { shown and head.row ~= cursor and title.rows[2] or { { " " } } } end
    if head.level == 2 then table.insert(below, { { "━━━━", "StudioAccent" } }) end
    if shown and head.row ~= cursor then
      api.nvim_buf_set_extmark(buf, titles, row, 0, { end_col = head.length, conceal = "", priority = 5000 })
      api.nvim_buf_set_extmark(buf, titles, row, 0, { virt_text = title.rows[1], virt_text_pos = "overlay", priority = 5000 })
    end
    if #above > 0 and row > 0 then api.nvim_buf_set_extmark(buf, titles, row, 0, { virt_lines = above, virt_lines_above = true }) end
    if #below > 0 then api.nvim_buf_set_extmark(buf, titles, row, 0, { virt_lines = below }) end
  end
end

-- What the corner of a cell says: how its last run went, or that it is out of date.
local function draw_chip(buf, id)
  local nb = M.open[buf]
  local cell, card = nb.cells[id], nb.cards[id]
  api.nvim_buf_del_extmark(buf, faults, id)
  for _, step in ipairs(cell.steps or {}) do api.nvim_buf_del_extmark(buf, step_faults, step.mark) end
  if card then card.faults = {} end
  local row = card and api.nvim_buf_get_extmark_by_id(buf, ids, id, {})[1]
  if not row then return end
  local text, count = {}, cell.count and ("[%d]"):format(cell.count) or "[ ]"
  if card.raw then count = "raw"
  elseif cell.running then
    local seconds = (vim.uv.hrtime() - cell.running) / 1e9
    -- The dot breathes while the cell runs.
    text, count = { "●", "StudioPulse" .. math.floor(3.5 + 2.5 * math.cos(seconds * 5) + 0.5), seconds >= 1 and (" %ds"):format(seconds) or "" }, "[*]"
  elseif cell.waits then text, count = { "waiting", "StudioHint" }, "[*]"
  elseif select(2, shown(cell)) then text = { "by line", "StudioHint" }
  elseif cell.edited then text = { "edited", "StudioEdited" }
  elseif cell.sign then text = { cell.sign, cell.hl } end
  text[1] = text[1] or ""
  local chip = { { text[1], text[2] or "StudioHint" }, { (text[3] or "") .. (text[1] ~= "" and "  " or ""), text[3] and "StudioMuted" or "StudioHint" }, { count, "StudioHint" } }
  local wide = vim.fn.strdisplaywidth(chip[1][1] .. chip[2][1] .. count)
  api.nvim_buf_set_extmark(buf, chips, row, 0, { id = id, virt_text = chip, virt_text_win_col = nb.edge - wide - #pad, hl_mode = "combine", priority = 300 })
  local function mark(space, mark_id, at)
    card.faults[at + 1] = true
    api.nvim_buf_set_extmark(buf, space, at, 0, { id = mark_id, line_hl_group = "StudioFault", priority = 20 })
  end
  for _, step in ipairs(cell.steps or {}) do
    local trace = not step.away and not step.gone and step.traces[#step.traces]
    if trace then mark(step_faults, step.mark, api.nvim_buf_get_extmark_by_id(buf, traces, trace.id, {})[1]) end
  end
  if select(2, shown(cell)) then return end
  local failed = not cell.edited and vim.iter(cell.outputs or {}):find(function(output) return output.error end)
  local first = failed and not failed.traces
  if first then failed.traces = {} end
  for _, frame in ipairs(failed and failed.error.frames or {}) do
    local blank = #(cell.source or ""):match("^[%s\n]*"):gsub("[^\n]", "")
    local at = row + blank + frame.line
    if frame.cell == failed.error.frames[1].cell and vim.trim(api.nvim_buf_get_lines(buf, at, at + 1, false)[1] or "") == frame.code then
      if first then table.insert(failed.traces, { code = frame.code, id = api.nvim_buf_set_extmark(buf, traces, at, 0, { end_row = at + 1, invalidate = true }) }) end
      mark(faults, id, at)
    end
  end
end

-- An error goes away once the line that caused it changes, or any of the code
-- if it doesn't say which line that was.
local function fixed(buf, cell)
  return vim.iter(cell.outputs or {}):any(function(output)
    if output.kind ~= "error" then return false end
    if #(output.traces or {}) == 0 then return cell.edited end
    return vim.iter(output.traces):any(function(trace)
      local row, _, mark = unpack(api.nvim_buf_get_extmark_by_id(buf, traces, trace.id, { details = true }))
      return mark.invalid or vim.trim(api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or "") ~= trace.code
    end)
  end)
end

-- Bring what is shown in line with the code as it is now.
local function refresh(buf, cell)
  local gone, changed = fixed(buf, cell), false
  if gone ~= (cell.gone or false) then cell.gone, changed = gone, true end
  for _, step in ipairs(cell.steps or {}) do
    local row, _, mark = unpack(api.nvim_buf_get_extmark_by_id(buf, steps, step.mark, { details = true }))
    local away = mark.invalid or false
    step.edited = away or table.concat(api.nvim_buf_get_lines(buf, row, mark.end_row + 1, false), "\n") ~= step.source
    gone = fixed(buf, step)
    if gone ~= step.gone or away ~= step.away then
      step.gone, step.away, changed = gone, away, true
      sort_out(step)
    end
  end
  return changed
end

function compare(buf, id, source)
  local cell = M.open[buf].cells[id]
  cell.text = source
  local edited = cell.source ~= nil and source ~= cell.source
  local same = edited == (cell.edited or false)
  cell.edited = edited
  if refresh(buf, cell) then
    draw_output(buf, id)
    return M.decorate(buf)
  end
  if not same then draw_chip(buf, id) end
end

local ticking = assert(vim.uv.new_timer())
local function tick()
  local going = false
  for buf, nb in pairs(M.open) do
    for id, cell in pairs(nb.cells) do
      if cell.running then going = true draw_chip(buf, id) end
    end
  end
  if not going then ticking:stop() end
end

-- Success glows for a moment and then steps back. An error stays.
local function settle(buf, id, step)
  local cell = M.open[buf] and M.open[buf].cells[id]
  if not cell or not cell.hl or cell.hl ~= "StudioGreen" .. (step > 1 and step - 1 or "") then return end
  cell.hl = step > 3 and "StudioHint" or "StudioGreen" .. step
  draw_chip(buf, id)
  if step <= 3 then vim.defer_fn(function() settle(buf, id, step + 1) end, 90) end
end

local corners = {}
require("utils.corners").changed.notebooks = function() for buf in pairs(M.open) do M.decorate(buf) end end

-- Redraw only when the cursor enters or leaves a heading. After a change this
-- runs before the cells are drawn again, and their rows may be gone.
function M.moved(buf)
  local nb, row, on = M.open[buf], api.nvim_win_get_cursor(0)[1], nil
  if nb.stale then return end
  for _, head in ipairs(nb.heads) do if head.row == row then on = row end end
  if on ~= nb.on then
    nb.on = on
    M.draw_titles(buf)
  end
  local card = nb.inside[row]
  local before = nb.here
  if card ~= before then
    nb.here = card
    for _, each in pairs({ before or false, card or false }) do
      if each then api.nvim__redraw({ buf = buf, range = { each.row - 1, each.close }, valid = true, flush = false }) end
    end
  end
  flow.moved(buf, nb)
end

-- Most typing stays within a line of code or text, which leaves the cells alone.
local function changed(buf, nb, first, last, new_last)
  if nb.stale then return end
  local line = last - first == 1 and new_last == last and api.nvim_buf_get_lines(buf, first, last, false)[1]
  local kind = nb.plain[last]
  -- Replacing a whole line, as commenting does, moves its marks to the next one.
  local lost = (kind == "code" or nb.lists[last]) and #api.nvim_buf_get_extmarks(buf, boxes, { first, 0 }, { first, -1 }, { limit = 1 }) == 0
  if not line or not kind or lost or line:find("^```") then nb.stale = true
  elseif kind == "text" then
    local list = nb.lists[last]
    if line == "" or line == rule or line:find("^[#>]") or list and line:sub(1, #list) ~= list or not list and line:find("^%s*[-*+] ") then nb.stale = true else nb.reflow = true end
  else
    local card = nb.inside[last]
    if not card.full and vim.fn.strdisplaywidth(line) > nb.edge then nb.stale = true end
    nb.touched = card
  end
end

function M.redraw(buf)
  local nb = M.open[buf]
  if nb.stale then
    M.decorate(buf)
    return M.moved(buf)
  end
  if nb.reflow then flow.draw(buf, nb) end
  if nb.touched then
    local card = nb.touched
    compare(buf, card.id, table.concat(api.nvim_buf_get_lines(buf, card.row, card.close - 1, false), "\n"))
  end
  nb.reflow, nb.touched = nil, nil
end

-- A cell that was cut and put back somewhere else keeps its output.
local function moved(buf, live, source)
  local nb, old = M.open[buf], nil
  for id, cell in pairs(nb.cells) do
    if not live[id] and cell.text == source and not cell.running and not cell.waits and (not old or id > old) then old = id end
  end
  if not old or not source:find("%S") then return { outputs = {} } end
  local cell = nb.cells[old]
  for _, space in ipairs({ ids, outs, chips, faults }) do api.nvim_buf_del_extmark(buf, space, old) end
  for _, output in ipairs(cell.outputs or {}) do output.traces = nil end
  nb.cells[old], cell.drawn = nil, nil
  return cell
end

-- Marks follow each code cell's fence, so its output moves along with it.
function M.decorate(buf)
  local nb = M.open[buf]
  nb.stale, nb.reflow, nb.plain = nil, nil, {}
  local marks, live = {}, {}
  for _, mark in ipairs(api.nvim_buf_get_extmarks(buf, ids, 0, -1, { details = true })) do
    if not mark[4].invalid and nb.cells[mark[1]] then marks[mark[2] + 1], live[mark[1]] = marks[mark[2] + 1] or mark[1], true end
  end
  api.nvim_buf_clear_namespace(buf, boxes, 0, -1)
  local seen, inside, win = {}, {}, vim.fn.bufwinid(buf)
  corners = require("utils.corners").get()
  nb.cards, nb.edge = {}, (win > 0 and api.nvim_win_get_width(win) or 90) - #margin - #pad - #margin
  for _, cell in ipairs(parse(buf)) do
    if cell.row then
      local id = marks[cell.row]
      if not id then
        id = api.nvim_buf_set_extmark(buf, ids, cell.row - 1, 0, { end_col = 3, invalidate = true })
        nb.cells[id], live[id] = moved(buf, live, cell.source), true
      end
      seen[id] = true
      local known, body = nb.cells[id], api.nvim_buf_get_lines(buf, cell.row - 1, cell.close, false)
      -- A line that needs the whole width takes the cell to the window's edge.
      local card = { id = id, row = cell.row, close = cell.close, raw = cell.type == "raw", full = false }
      for i = 2, #body - 1 do card.full = card.full or #body[i] > nb.edge and vim.fn.strdisplaywidth(body[i]) > nb.edge end
      nb.cards[id] = card
      api.nvim_buf_set_extmark(buf, boxes, cell.row - 1, 0, { end_col = #body[1], conceal = "" })
      api.nvim_buf_set_extmark(buf, boxes, cell.close - 1, 0, { end_col = #body[#body], conceal = "" })
      for row = cell.row + 1, cell.close - 1 do nb.plain[row] = "code" end
      for row = cell.row, cell.close do
        inside[row] = card
        local corner = row == cell.row and corners[5] or row == cell.close and corners[7]
        api.nvim_buf_set_extmark(buf, boxes, row - 1, 0, {
          line_hl_group = "StudioCode", priority = 10, virt_text_win_col = not card.full and nb.edge - (corner and 1 or 0) or nil,
          virt_text = not card.full and { corner or { "" }, { margin, "Normal" } } or nil,
        })
      end
      known.text = cell.source
      known.edited = known.source ~= nil and known.source ~= cell.source
      if refresh(buf, known) then draw_output(buf, id) end
      local at = api.nvim_buf_get_extmark_by_id(buf, outs, id, {})
      if known.lines and (known.drawn ~= known.lines or at[1] ~= cell.close - 1) then
        api.nvim_buf_set_extmark(buf, outs, cell.close - 1, 0, { id = id, virt_lines = known.lines, virt_lines_leftcol = true })
        known.drawn = known.lines
      end
    end
  end
  nb.inside, nb.here = inside, inside[win > 0 and api.nvim_win_get_cursor(win)[1] or 0]
  for id in pairs(nb.cells) do
    if not seen[id] then api.nvim_buf_del_extmark(buf, chips, id) end
    draw_chip(buf, id)
  end
  for _, mark in ipairs(api.nvim_buf_get_extmarks(buf, outs, 0, -1, {})) do
    if not seen[mark[1]] then
      api.nvim_buf_del_extmark(buf, outs, mark[1])
      nb.cells[mark[1]].drawn = nil
    end
  end
  nb.heads, nb.quoted, nb.lists = {}, {}, {}
  local open, divider
  for row, line in ipairs(api.nvim_buf_get_lines(buf, 0, -1, false)) do
    -- Show sample output in the text the way real output looks.
    if inside[row] then open = nil end
    local fence = not inside[row] and line:match("^(```+)")
    if fence or open then
      nb.quoted[row] = true
      if fence and (not open or line == open) then
        open = not open and fence or nil
        api.nvim_buf_set_extmark(buf, boxes, row - 1, 0, { end_col = #line, conceal = "" })
      else
        nb.quoted[row] = "bar"
        api.nvim_buf_set_extmark(buf, boxes, row - 1, 0, { end_col = #line, hl_group = "StudioText", priority = 200 })
      end
    end
    -- A quote's bar is drawn in the margin, so it runs along wrapped lines too.
    local mark = not inside[row] and not nb.quoted[row] and line:match("^>%s?")
    if mark then
      nb.quoted[row] = "quote"
      api.nvim_buf_set_extmark(buf, boxes, row - 1, 0, { end_col = #mark, conceal = "" })
    end
    -- Hide the #s of a heading, except on the cursor's line.
    local hashes = line:match("^#+%s+")
    if hashes and not inside[row] and not nb.quoted[row] then
      local text = vim.trim(line:sub(#hashes + 1))
      if text ~= "" then table.insert(nb.heads, { divider = divider, row = row, level = #vim.trim(hashes), text = text, length = #line }) end
      api.nvim_buf_set_extmark(buf, boxes, row - 1, 0, { end_col = #hashes, conceal = "" })
      api.nvim_buf_set_extmark(buf, boxes, row - 1, #hashes, { end_col = #line, hl_group = "StudioTab", priority = 200 })
    end
    -- Bullets and tasks, as in notes.
    local indent, task, done = line:match("^(%s*)[-*+] (%[([ xX])%] )")
    indent = indent or line:match("^(%s*)[-*+] ")
    if indent and not inside[row] and not nb.quoted[row] then
      api.nvim_buf_set_extmark(buf, boxes, row - 1, #indent, {
        end_col = #indent + (task and 5 or 1), conceal = task and (done == " " and "󰄱" or "") or "•", hl_group = task and done ~= " " and "StudioAccent" or "StudioMuted", priority = 5000,
      })
      if task and done ~= " " then api.nvim_buf_set_extmark(buf, boxes, row - 1, #indent + 6, { end_col = #line, hl_group = "StudioHint", priority = 4000 }) end
      nb.lists[row] = line:sub(1, #indent + (task and 6 or 2))
    end
    if line == rule then
      divider = row
      api.nvim_buf_set_extmark(buf, boxes, row - 1, 0, { virt_text = { { ("─"):rep(#rule), "StudioRule" } }, virt_text_pos = "overlay" })
    elseif line ~= "" then
      divider = nil
      if not inside[row] and not nb.quoted[row] and not line:find("^#") then nb.plain[row] = "text" end
    end
  end
  M.draw_titles(buf)
  flow.draw(buf, nb)
end

-- v:lnum is wrong below output that is partly scrolled away, so note each line as it is drawn.
local drawing
api.nvim_set_decoration_provider(api.nvim_create_namespace("studio.rows"), {
  on_win = function(_, _, buf) return M.open[buf] ~= nil end,
  on_line = function(_, _, _, row) drawing = row + 1 end,
})

-- The left margin. Cells reach into it, so code lines up with the text.
function M.margin()
  local nb, row = M.open[api.nvim_get_current_buf()], drawing
  if not nb or not nb.inside or vim.v.virtnum < 0 then return margin .. pad end
  local card, quote = nb.inside[row], nb.quoted[row]
  if quote == "bar" or quote == "quote" then return margin .. (quote == "bar" and "%#StudioHint#▎ " or "%#StudioAccent#▎ ") end
  if not card then return margin .. pad end
  local here = card == nb.here
  local corner = vim.v.virtnum == 0 and (row == card.row and corners[here and 0 or 4] or row == card.close and corners[here and 2 or 6])
  if corner then return ("%s%%#%s#%s%%#StudioCode# "):format(margin, corner[2], corner[1]) end
  if card.faults[row] then return margin .. "%#StudioFaultEdge#▎ " end
  return margin .. (here and "%#StudioEdge#▎" or "%#StudioCode# ") .. "%#StudioCode# "
end

-- New lines in a cell start where the code goes on.
function M.indent()
  local nb = M.open[api.nvim_get_current_buf()]
  local above = vim.fn.getline(vim.v.lnum - 1)
  local card = nb and nb.inside and (nb.inside[vim.v.lnum - 1] or nb.inside[vim.v.lnum])
  if not card or vim.v.lnum - 1 <= card.row or not above:find(nb.lang == "python" and "[:%[%({]%s*$" or "[%[%({]%s*$") then return -1 end
  return vim.fn.indent(vim.v.lnum - 1) + (nb.lang == "r" and 2 or 4)
end

-- The mark of the code cell whose fence is on this row.
local function find(buf, row)
  for _, mark in ipairs(api.nvim_buf_get_extmarks(buf, ids, { row - 1, 0 }, { row - 1, -1 }, { details = true })) do
    if not mark[4].invalid and M.open[buf].cells[mark[1]] then return mark[1] end
  end
end

function M.read(buf, path)
  local file = bridge({ "read", path })
  if file.error then
    api.nvim_buf_set_lines(buf, 0, -1, false, { file.error })
    vim.bo[buf].modifiable, vim.bo[buf].modified = false, false
    return
  end
  local lines, rows, last = {}, {}, nil
  local lang = file.lang
  for i, cell in ipairs(file.cells) do
    if #lines > 0 then table.insert(lines, "") end
    if cell.type == "markdown" then
      local source = cell.source:gsub("^\n+", ""):gsub("\n+$", "")
      if last == "markdown" or not source:find("%S") then table.insert(lines, rule) end
      vim.list_extend(lines, vim.split(source, "\n"))
    else
      local fence = "```"
      for ticks in ("\n" .. cell.source):gmatch("\n(```+)") do if #ticks >= #fence then fence = ticks .. "`" end end
      table.insert(lines, fence .. "{" .. (cell.type == "raw" and "raw" or lang) .. "}")
      rows[i] = #lines
      vim.list_extend(lines, vim.split(cell.source, "\n"))
      table.insert(lines, fence)
    end
    last = cell.type
  end
  if M.open[buf] then M.close(buf) end
  local levels = vim.bo[buf].undolevels
  vim.bo[buf].undolevels = -1
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].undolevels = levels
  local nb = { raw = file.raw, lang = lang, kernel = file.kernel, cells = {}, stamp = vim.uv.fs_stat(path), stale = true }
  M.open[buf] = nb
  api.nvim_buf_attach(buf, false, { on_lines = function(_, _, _, first, last, new_last)
    if M.open[buf] ~= nb then return true end
    changed(buf, nb, first, last, new_last)
  end })
  api.nvim_buf_clear_namespace(buf, ids, 0, -1)
  api.nvim_buf_clear_namespace(buf, outs, 0, -1)
  for i, row in pairs(rows) do
    local id = api.nvim_buf_set_extmark(buf, ids, row - 1, 0, { end_col = 3, invalidate = true })
    local cell = file.cells[i]
    nb.cells[id] = { orig = i - 1, count = cell.count, outputs = cell.outputs, source = cell.count and cell.source }
  end
  if #parse(buf) ~= #file.cells then
    vim.bo[buf].modifiable = false
    vim.notify("This notebook has text that looks like a cell, so it is read-only here.", vim.log.levels.WARN)
  end
  vim.b[buf].studio_notebook = true
  vim.bo[buf].buftype, vim.bo[buf].modified = "acwrite", false
end

function M.draw(buf)
  M.open[buf].width = api.nvim_win_get_width(0)
  for id, cell in pairs(M.open[buf].cells) do
    if #(cell.outputs or {}) > 0 then draw_output(buf, id) end
  end
  show_plots(buf)
  M.decorate(buf)
end

function M.write(buf, path)
  local nb, cells = M.open[buf], {}
  local own = vim.fs.normalize(path) == vim.fs.normalize(api.nvim_buf_get_name(buf))
  local now = vim.uv.fs_stat(path)
  if vim.v.cmdbang == 0 and now and not (own and nb.stamp and vim.deep_equal(now.mtime, nb.stamp.mtime)) then
    local text = own and "The notebook changed on disk. Use :w! to replace it, or :e! to load it." or "File exists (add ! to override)"
    return vim.schedule(function() vim.notify(text, vim.log.levels.WARN) end)
  end
  local found = parse(buf)
  for i, cell in ipairs(found) do
    local known = cell.type == "code" and nb.cells[find(buf, cell.row)] or cell.type == "raw" and nb.cells[find(buf, cell.row)] or {}
    cells[i] = { type = cell.type, source = cell.source, orig = known.orig, count = known.count, gone = known.gone }
    if known.gone then known.outputs, known.gone = kept(known), nil end
    if known.ran then
      cells[i].outputs = vim.tbl_map(function(output) return output.raw end, known.outputs)
      if #cells[i].outputs == 0 then cells[i].outputs = vim.empty_dict() end
    end
  end
  nb.raw = bridge({ "write" }, vim.json.encode({ raw = nb.raw, path = path, cells = cells })).raw
  for i, cell in ipairs(found) do
    local known = cell.row and nb.cells[find(buf, cell.row)]
    if known then known.orig, known.ran = i - 1, nil end
  end
  local kept = {}
  for _, cell in ipairs(found) do if cell.row then kept[find(buf, cell.row)] = true end end
  -- Undo can bring back a deleted cell, which is new to the saved file.
  for id, cell in pairs(nb.cells) do
    if not kept[id] then
      cell.orig = nil
      cell.ran = #(cell.outputs or {}) > 0 and cell.outputs[1].raw ~= nil
    end
  end
  if own then
    nb.stamp = vim.uv.fs_stat(path)
    vim.bo[buf].modified = false
  end
end

local function take(target, ev)
  target.old = target.old or {}
  if target.clear then
    vim.list_extend(target.old, target.outputs)
    target.outputs, target.clear = {}, nil
  end
  if ev.update then table.insert(target.old, table.remove(target.outputs)) end
  local output = {
    kind = ev.kind, text = ev.text, path = ev.path, night = ev.night, figure = ev.figure, error = ev.error, table = ev.table, raw = ev.raw,
    stream = ev.raw:find('"output_type": "stream"', 1, true) ~= nil,
  }
  -- The plot from before stays until the new one is ready.
  for i, was in ipairs(ev.kind == "image" and target.old or {}) do
    if was.rows then
      output.rows, output.before = was.rows, table.remove(target.old, i)
      break
    end
  end
  table.insert(target.outputs, output)
  return output
end

local function drop_steps(buf, cell, turn)
  cell.steps = vim.tbl_filter(function(step)
    if turn and step.turn >= turn then return true end
    drop(step)
    for space, mark in pairs({ [steps] = step.mark, [step_faults] = step.mark, [ticks] = step.tick }) do api.nvim_buf_del_extmark(buf, space, mark) end
  end, cell.steps or {})
end

-- The whole cell takes over from its single lines, whose plots stay until then.
local function adopt(buf, cell, turn)
  cell.old = cell.old or {}
  if select(2, shown(cell)) then
    for _, output in ipairs(cell.outputs) do output.rows = nil end
  end
  for _, step in ipairs(cell.steps or {}) do
    if step.turn < turn then
      vim.list_extend(cell.old, vim.tbl_filter(function(output) return output.kind == "image" end, step.outputs))
      step.outputs = {}
    end
  end
  drop_steps(buf, cell, turn)
end

-- A plot that a later line adds to is drawn again where it was.
local function same_plot(cell, step, ev)
  for _, other in ipairs(cell.steps) do
    local skip = other.away or other == step and step.clear
    for i, output in ipairs(skip and {} or other.outputs) do
      if output.kind == "image" and output.path == ev.path and (other == step or output.figure == ev.figure) then
        output.figure = output.figure or ev.figure
        return true
      elseif ev.figure and output.figure == ev.figure then
        other.outputs[i] = vim.tbl_extend("force", output, { path = ev.path, night = ev.night, raw = ev.raw, before = output })
        other.outputs[i].placed = nil
        sort_out(other)
        return true
      end
    end
  end
end

-- An error's lines, counted within the cell.
local function trace(buf, cell, step, fence, err)
  local own = err.frames[1] and err.frames[1].cell
  for _, frame in ipairs(err.frames) do
    local from = frame.cell == own and step or vim.iter(cell.steps):find(function(other) return other.count == frame.cell and not other.away end)
    local row = from and api.nvim_buf_get_extmark_by_id(buf, steps, from.mark, {})[1]
    if row then
      local at = row + frame.line - 1
      local line = vim.trim(api.nvim_buf_get_lines(buf, at, at + 1, false)[1] or "")
      frame.code, frame.cell, frame.line = frame.code or line, own, at + 1 - fence
      if line == frame.code then table.insert(step.traces, { code = line, id = api.nvim_buf_set_extmark(buf, traces, at, 0, { end_row = at + 1, invalidate = true }) }) end
    end
  end
end

-- Run some lines of a cell. Their output shows below it until the whole cell
-- runs, but isn't saved: the file keeps one result for the whole cell.
function M.step(buf, cell, first, last, tick)
  local id = find(buf, cell.fence)
  local known, lines = M.open[buf].cells[id], api.nvim_buf_get_lines(buf, first - 1, last, false)
  local step = { source = table.concat(lines, "\n"), outputs = {}, traces = {}, clear = true, turn = known.turn or 0, tick = tick, edited = false, gone = false, away = false }
  known.steps = known.steps or {}
  local at = #known.steps + 1
  for i = #known.steps, 1, -1 do
    local old = known.steps[i]
    local row, _, mark = unpack(api.nvim_buf_get_extmark_by_id(buf, steps, old.mark, { details = true }))
    if not mark.invalid and row >= first - 1 and mark.end_row < last then
      -- The old output stays until there is something to put in its place.
      step.outputs = vim.list_extend(kept(old), step.outputs)
      step.before = not old.finished and old or step.before
      old.outputs, old.tick, old.turn, at = {}, nil, -1, i
    end
  end
  drop_steps(buf, known, 0)
  step.mark = api.nvim_buf_set_extmark(buf, steps, first - 1, 0, { end_row = last - 1, end_col = #lines[#lines], invalidate = true })
  if step.before then step.before.mark = step.mark end
  table.insert(known.steps, math.min(at, #known.steps + 1), step)
  sort_out(step)
  local function draw()
    if not step.waiting or not M.open[buf] or M.open[buf].cells[id] ~= known then return end
    step.waiting = nil
    if step.finished then
      close(step.old)
      step.old = nil
    end
    sort_out(step)
    show_images(buf, id)
    draw_output(buf, id)
    if known.drawn then draw_chip(buf, id) else M.decorate(buf) end
  end
  return step, function(ev)
    if not M.open[buf] or M.open[buf].cells[id] ~= known then return end
    if ev.ev == "clear" then step.clear = true
    elseif ev.ev == "output" then
      step.drew = step.drew or ev.kind == "image"
      if ev.kind ~= "image" or not same_plot(known, step, ev) then
        local whole = not select(2, shown(known)) and vim.iter(known.outputs):find(function(was) return was.rows end)
        local output = take(step, ev)
        if output.kind == "image" and not output.rows and whole then output.rows = whole.rows end
        if output.error then
          step.traces = {}
          output.traces = step.traces
          trace(buf, known, step, api.nvim_buf_get_extmark_by_id(buf, ids, id, {})[1] + 1, output.error)
        end
      end
      if not step.waiting then vim.defer_fn(draw, 30) end
      step.waiting = true
    elseif ev.ev == "done" then
      step.count, step.finished = ev.count, true
      if step.clear and ev.status == "aborted" and step.before then
        -- Skipped, because the same line had just failed.
        step.outputs, step.traces, step.clear = step.before.outputs, step.before.traces, nil
      elseif step.clear then
        step.old, step.outputs, step.clear = vim.list_extend(step.old or {}, step.outputs), {}, nil
      end
      step.waiting = true
      draw()
      -- An error below the edge of the window is named beside its line.
      local win, card = vim.fn.bufwinid(buf), M.open[buf].cards[id]
      local err = vim.iter(step.outputs):find(function(output) return output.error end)
      if not err or win < 0 or not card then return end
      local info, at = vim.fn.getwininfo(win)[1], vim.fn.screenpos(win, card.close, 1).row
      if at == 0 or at + #known.lines > info.winrow + info.winbar + info.height - 1 then
        step.beside = vim.split(err.error.name .. ": " .. err.error.message, "\n")[1]:sub(1, 100)
      end
    end
  end
end

function M.reveal(buf, id)
  local nb = M.open[buf]
  local card = nb.cards[id]
  if api.nvim_get_current_buf() == buf and card and nb.here == card then require("utils.reveal")(card.close, #(nb.cells[id].lines or {})) end
end

function M.run(buf, s, cell)
  local id = find(buf, cell.fence)
  local known = M.open[buf].cells[id]
  -- The old output stays until there is something to put in its place.
  known.turn = (known.turn or 0) + 1
  local turn, finished, since = known.turn, false, nil
  vim.bo[buf].modified = true
  vim.defer_fn(function()
    if finished or known.turn ~= turn or not M.open[buf] or not M.open[buf].cells[id] then return end
    known.running, known.waits = since, not since
    draw_chip(buf, id)
    ticking:start(0, 80, vim.schedule_wrap(tick))
  end, 200)
  -- Draw a few times a second at most, however fast the output comes.
  local function draw()
    if not known.waiting or not M.open[buf] or M.open[buf].cells[id] ~= known then return end
    known.waiting = nil
    drop_steps(buf, known, turn)
    if finished then
      close(known.old)
      known.old = nil
    end
    show_images(buf, id)
    draw_output(buf, id)
    if not known.drawn then M.decorate(buf) end
  end
  local source = table.concat(api.nvim_buf_get_lines(buf, cell.first - 1, cell.last, false), "\n")
  local before = known.source
  known.source, known.edited, known.sign = source, false, nil
  session.run(s, source, { echo = false, keep = false, on = function(ev)
    if not M.open[buf] or not M.open[buf].cells[id] then return end
    if ev.ev == "begin" then
      since, known.clear = vim.uv.hrtime(), true
      if known.waits then
        known.running, known.waits = since, nil
        ticking:start(0, 80, vim.schedule_wrap(tick))
      end
    elseif ev.ev == "clear" then
      known.clear = true
    elseif ev.ev == "output" then
      known.ran = true
      if known.clear then adopt(buf, known, turn) end
      take(known, ev)
      if not known.waiting then vim.defer_fn(draw, 30) end
      known.waiting = true
    elseif ev.ev == "done" then
      finished, known.ran, known.waiting = true, true, true
      draw()
      if known.clear then
        drop(known)
        known.clear = nil
        drop_steps(buf, known, turn)
        draw_output(buf, id)
      end
      local seconds = since and (vim.uv.hrtime() - since) / 1e9 or 0
      local time = seconds >= 0.1 and (seconds < 60 and (" %.1fs"):format(seconds) or (" %dm %ds"):format(seconds / 60, seconds % 60)) or ""
      known.running, known.waits, known.count = nil, nil, ev.count
      if ev.status == "ok" then
        known.sign, known.hl = "✓" .. time, "StudioGreen"
        vim.defer_fn(function() settle(buf, id, 1) end, 900)
      elseif ev.status == "error" then known.sign, known.hl = "✗" .. time, "StudioRed"
      else known.sign, known.hl, known.source = "skipped", "StudioHint", since and source or before end
      vim.bo[buf].modified = true
      draw_chip(buf, id)
      known.fresh = true
      M.reveal(buf, id)
    end
  end })
end

-- Take away what a cell printed, also from the file at the next save.
function M.clear(buf, cell)
  local id = find(buf, cell.fence)
  local known = M.open[buf].cells[id]
  if known.running or known.waits or vim.iter(known.steps or {}):any(function(step) return not step.finished end) then
    return vim.notify("Still running. Space r i stops it.", vim.log.levels.INFO, { title = "Cells", id = "cells" })
  end
  if known.count or #(known.outputs or {}) > 0 then known.ran, vim.bo[buf].modified = true, true end
  drop_steps(buf, known)
  drop(known)
  known.source, known.count, known.sign, known.edited, known.gone = nil, nil, nil, false, nil
  draw_output(buf, id)
  draw_chip(buf, id)
end

function M.show_output(buf, cell)
  local lines = {}
  for _, outputs in ipairs((shown(M.open[buf].cells[find(buf, cell.fence)]))) do
    for _, output in ipairs(outputs) do
      if output.kind ~= "image" then vim.list_extend(lines, vim.split((output.text:gsub("\n$", "")), "\n")) end
    end
  end
  if #lines > 0 then session.float(lines, "Output") end
end

function M.close(buf)
  for _, cell in pairs(M.open[buf].cells) do
    drop(cell)
    for _, step in ipairs(cell.steps or {}) do drop(step) end
  end
  M.open[buf] = nil
end

return M
