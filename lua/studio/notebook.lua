-- Edit .ipynb files as notes, with each code cell's output below it.
local M = { open = {} }
local api = vim.api
local session, code, images = require("studio.session"), require("studio.code"), require("studio.images")
local ids = api.nvim_create_namespace("studio.cells")
local boxes = api.nvim_create_namespace("studio.boxes")
local outs = api.nvim_create_namespace("studio.outputs")
local rule = "<!-- cell -->"
local rows_shown = 20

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
  local out, at = { { "  " } }, 0
  for _, mark in ipairs(marks) do
    table.insert(out, { text:sub(at + 1, mark[1]), "StudioText" })
    table.insert(out, { text:sub(mark[1] + 1, mark[2]), mark[3] })
    at = mark[2]
  end
  table.insert(out, { text:sub(at + 1), "StudioText" })
  return out
end

local function draw_output(buf, id)
  local cell = M.open[buf].cells[id]
  local lines, text = {}, {}
  local function flush()
    while #text > 0 and not text[#text]:find("%S") do table.remove(text) end
    for i = 1, math.min(#text, rows_shown) do table.insert(lines, chunks(text[i])) end
    if #text > rows_shown then
      table.insert(lines, { { ("  … %d more lines · <leader>ro"):format(#text - rows_shown), "StudioMuted" } })
    end
    text = {}
  end
  for _, output in ipairs(cell.outputs or {}) do
    if output.kind == "image" then
      flush()
      for _, line in ipairs(output.rows or {}) do table.insert(lines, vim.list_extend({ { "  " } }, line)) end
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
  flush()
  if #lines > 0 then table.insert(lines, { { " " } }) end
  cell.lines = lines
  M.decorate(buf)
end

local function show_images(buf, id)
  local cell = M.open[buf].cells[id]
  for _, output in ipairs(cell.outputs) do
    if output.kind == "image" and not output.placed then
      local win = vim.fn.bufwinid(buf)
      local wide = win > 0 and api.nvim_win_get_width(win) or 90
      output.placed = images.place(output.path, wide - 6, rows_shown, function(rows)
        output.rows = rows
        if M.open[buf] then draw_output(buf, id) end
      end, 1)
    end
  end
end

-- Fit the plots again after the window changes width.
function M.refit(buf)
  local win, nb = vim.fn.bufwinid(buf), M.open[buf]
  if win < 0 or not nb or nb.width == api.nvim_win_get_width(win) then return end
  nb.width = api.nvim_win_get_width(win)
  for id, cell in pairs(nb.cells) do
    for _, output in ipairs(cell.outputs or {}) do
      if output.placed then output.placed:close() output.placed = nil end
    end
    show_images(buf, id)
  end
end

local function drop(cell)
  for _, output in ipairs(cell.outputs or {}) do if output.placed then output.placed:close() end end
  cell.outputs = {}
end

-- Marks follow each code cell's fence, so its output moves along with it.
function M.decorate(buf)
  local nb = M.open[buf]
  local marks = {}
  for _, mark in ipairs(api.nvim_buf_get_extmarks(buf, ids, 0, -1, { details = true })) do
    if not mark[4].invalid and nb.cells[mark[1]] then marks[mark[2] + 1] = marks[mark[2] + 1] or mark[1] end
  end
  api.nvim_buf_clear_namespace(buf, boxes, 0, -1)
  local seen, inside = {}, {}
  for _, cell in ipairs(parse(buf)) do
    if cell.row then
      local id = marks[cell.row]
      if not id then
        id = api.nvim_buf_set_extmark(buf, ids, cell.row - 1, 0, { end_col = 3, invalidate = true })
        nb.cells[id] = { outputs = {} }
      end
      seen[id] = true
      local known = nb.cells[id]
      local fence, sign = api.nvim_buf_get_lines(buf, cell.row - 1, cell.row, false)[1], known.sign or ""
      local label = cell.type == "raw" and "raw" or known.count and ("[%d]"):format(known.count) or known.running and "[*]" or "[ ]"
      api.nvim_buf_set_extmark(buf, boxes, cell.row - 1, 0, { end_col = #fence, conceal = "" })
      api.nvim_buf_set_extmark(buf, boxes, cell.row - 1, 0, { virt_text = { { label .. " ", "StudioMuted" }, { sign, known.hl or "StudioMuted" } }, virt_text_pos = "right_align", hl_mode = "combine" })
      api.nvim_buf_set_extmark(buf, boxes, cell.close - 1, 0, { end_col = #fence:match("^`+"), conceal = "" })
      for row = cell.row, cell.close do inside[row] = true api.nvim_buf_set_extmark(buf, boxes, row - 1, 0, { line_hl_group = "StudioCode", priority = 10 }) end
      local at = api.nvim_buf_get_extmark_by_id(buf, outs, id, {})
      if known.lines and (known.drawn ~= known.lines or at[1] ~= cell.close - 1) then
        api.nvim_buf_set_extmark(buf, outs, cell.close - 1, 0, { id = id, virt_lines = known.lines })
        known.drawn = known.lines
      end
    end
  end
  for _, mark in ipairs(api.nvim_buf_get_extmarks(buf, outs, 0, -1, {})) do
    if not seen[mark[1]] then
      api.nvim_buf_del_extmark(buf, outs, mark[1])
      nb.cells[mark[1]].drawn = nil
    end
  end
  for row, line in ipairs(api.nvim_buf_get_lines(buf, 0, -1, false)) do
    -- Hide the #s of a heading, except on the cursor's line.
    local hashes = line:match("^#+%s+")
    if hashes and not inside[row] then
      api.nvim_buf_set_extmark(buf, boxes, row - 1, 0, { end_col = #hashes, conceal = "" })
      api.nvim_buf_set_extmark(buf, boxes, row - 1, #hashes, { end_col = #line, hl_group = "StudioTab", priority = 200 })
    end
    if line == rule then
      api.nvim_buf_set_extmark(buf, boxes, row - 1, 0, { virt_text = { { ("─"):rep(#rule), "StudioRule" } }, virt_text_pos = "overlay" })
    end
  end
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
  local nb = { raw = file.raw, lang = lang, kernel = file.kernel, cells = {}, stamp = vim.uv.fs_stat(path) }
  M.open[buf] = nb
  api.nvim_buf_clear_namespace(buf, ids, 0, -1)
  api.nvim_buf_clear_namespace(buf, outs, 0, -1)
  for i, row in pairs(rows) do
    local id = api.nvim_buf_set_extmark(buf, ids, row - 1, 0, { end_col = 3, invalidate = true })
    nb.cells[id] = { orig = i - 1, count = file.cells[i].count, outputs = file.cells[i].outputs }
  end
  if #parse(buf) ~= #file.cells then
    vim.bo[buf].modifiable = false
    vim.notify("This notebook has text that looks like a cell, so it is read-only here.", vim.log.levels.WARN)
  end
  vim.b[buf].studio_notebook = true
  vim.bo[buf].buftype, vim.bo[buf].modified = "acwrite", false
end

function M.draw(buf)
  M.decorate(buf)
  for id, cell in pairs(M.open[buf].cells) do
    show_images(buf, id)
    if #(cell.outputs or {}) > 0 then draw_output(buf, id) end
  end
end

function M.write(buf, path)
  local nb, cells = M.open[buf], {}
  local own = vim.fs.normalize(path) == vim.fs.normalize(api.nvim_buf_get_name(buf))
  local now = vim.uv.fs_stat(path)
  if vim.v.cmdbang == 0 and now and not (own and nb.stamp and vim.deep_equal(now.mtime, nb.stamp.mtime)) then
    error(own and "The notebook changed on disk. Use :w! to replace it, or :e! to load it." or "File exists (add ! to override)", 0)
  end
  local found = parse(buf)
  for i, cell in ipairs(found) do
    local known = cell.type == "code" and nb.cells[find(buf, cell.row)] or cell.type == "raw" and nb.cells[find(buf, cell.row)] or {}
    cells[i] = { type = cell.type, source = cell.source, orig = known.orig, count = known.count }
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

function M.run(buf, s, cell)
  local id = find(buf, cell.fence)
  local known = M.open[buf].cells[id]
  drop(known)
  known.count, known.running, known.sign, known.hl, known.ran, known.lines = nil, true, "…", "StudioMuted", true, {}
  vim.bo[buf].modified = true
  M.decorate(buf)
  local since
  local source = table.concat(api.nvim_buf_get_lines(buf, cell.first - 1, cell.last, false), "\n")
  session.run(s, source, { echo = false, keep = false, on = function(ev)
    if not M.open[buf] or not M.open[buf].cells[id] then return end
    if ev.ev == "begin" then
      since = vim.uv.hrtime()
    elseif ev.ev == "clear" then
      known.clear = true
    elseif ev.ev == "output" then
      if known.clear then drop(known) known.clear = nil end
      if ev.update then
        local last = table.remove(known.outputs)
        if last and last.placed then last.placed:close() end
      end
      table.insert(known.outputs, { kind = ev.kind, text = ev.text, path = ev.path, raw = ev.raw, stream = ev.raw:find('"output_type": "stream"', 1, true) ~= nil })
      show_images(buf, id)
      draw_output(buf, id)
    elseif ev.ev == "done" then
      if known.clear then drop(known) known.clear = nil draw_output(buf, id) end
      local seconds = since and (vim.uv.hrtime() - since) / 1e9 or 0
      local time = seconds >= 0.1 and (seconds < 60 and (" %.1fs"):format(seconds) or (" %dm %ds"):format(seconds / 60, seconds % 60)) or ""
      known.running, known.count = nil, ev.count
      known.sign, known.hl = (ev.status == "ok" and "✓" or ev.status == "error" and "✗" or "–") .. time, ev.status == "ok" and "StudioGreen" or ev.status == "error" and "StudioRed" or "StudioMuted"
      vim.bo[buf].modified = true
      M.decorate(buf)
    end
  end })
end

function M.show_output(buf, cell)
  local lines = {}
  for _, output in ipairs(M.open[buf].cells[find(buf, cell.fence)].outputs or {}) do
    if output.kind ~= "image" then vim.list_extend(lines, vim.split(output.text, "\n")) end
  end
  if #lines > 0 then session.float(lines, "Output") end
end

function M.close(buf)
  for _, cell in pairs(M.open[buf].cells) do drop(cell) end
  M.open[buf] = nil
end

return M
