-- One Jupyter kernel with its console, plots and variables.
local M = { all = {} }
local api = vim.api
local images = require("studio.images")
local python = vim.fn.stdpath("data") .. "/phd-cells/bin/python"
local bridge = vim.fn.stdpath("config") .. "/lua/studio/bridge.py"
local ns = api.nvim_create_namespace("studio.console")
local panes = { tab = "variables" }
M.panes, M.python, M.bridge = panes, python, bridge

local names = { python = "Python", r = "R", julia = "Julia" }
local ansi = { ["30"] = "Muted", ["31"] = "Red", ["32"] = "Green", ["33"] = "Yellow", ["34"] = "Blue", ["35"] = "Magenta", ["36"] = "Cyan", ["37"] = "Text" }

-- Split colored terminal text into plain text and highlights.
function M.plain(line)
  local out, marks, at, open = {}, {}, 0, nil
  local pos = 1
  while true do
    local first, last, codes, kind = line:find("\27%[([%d;?]*)(%a)", pos)
    local text = line:sub(pos, (first or 0) - 1)
    if text ~= "" then
      table.insert(out, text)
      if open then table.insert(marks, { at, at + #text, "Studio" .. open }) end
      at = at + #text
    end
    if not first then break end
    if kind == "m" then
      if codes == "" then open = nil end
      for code in codes:gmatch("%d+") do
        if code == "0" or code == "39" then open = nil end
        open = ansi[code] or ansi[code:gsub("^9", "3")] or open
      end
    end
    pos = last + 1
  end
  return table.concat(out), marks
end

local function follow(s)
  local last = api.nvim_buf_line_count(s.console)
  for _, win in ipairs(vim.fn.win_findbuf(s.console)) do
    if win ~= api.nvim_get_current_win() then
      api.nvim_win_set_cursor(win, { last, 0 })
      api.nvim_win_call(win, function() vim.cmd("normal! zb") end)
    end
  end
end

local function append(s, lines, replace)
  vim.bo[s.console].modifiable = true
  local count = api.nvim_buf_line_count(s.console)
  local first = (replace or s.empty) and count - 1 or count
  s.empty = false
  local text, marks = {}, {}
  for i, line in ipairs(lines) do text[i], marks[i] = M.plain(line) end
  api.nvim_buf_set_lines(s.console, first, -1, false, text)
  for i, line in ipairs(marks) do
    for _, mark in ipairs(line) do
      api.nvim_buf_set_extmark(s.console, ns, first + i - 1, mark[1], { end_col = mark[2], hl_group = mark[3] })
    end
  end
  -- Marks outlive the text under them, and would pile up on the next line.
  if count > 6000 then
    api.nvim_buf_clear_namespace(s.console, ns, 0, 1000)
    api.nvim_buf_set_lines(s.console, 0, 1000, false, {})
  end
  vim.bo[s.console].modifiable = false
  follow(s)
  return math.min(first, api.nvim_buf_line_count(s.console) - #lines)
end

-- Streams can stop mid-line and rewrite it, like a progress bar.
local function stream(s, text)
  s.printed = true
  local lines = vim.split((s.partial or "") .. text, "\n", { plain = true })
  for i, line in ipairs(lines) do lines[i] = line:gsub("\r+$", ""):match("[^\r]*$") end
  local tail = lines[#lines]
  if tail == "" then table.remove(lines) end
  if #lines > 0 then append(s, lines, s.partial ~= nil) end
  s.partial = tail ~= "" and tail or nil
end

local function echo(s, code)
  s.partial = nil
  local lines = vim.split(vim.trim(code), "\n")
  local more = #lines - 6
  if more > 1 then lines = vim.list_slice(lines, 1, 6) else more = 0 end
  local shown = vim.deepcopy(lines)
  if more > 0 then table.insert(shown, ("… %d more lines"):format(more)) end
  -- Code that printed nothing doesn't need a blank line after it.
  local gap = not s.empty and s.printed
  s.printed = #lines > 1
  if gap then table.insert(shown, 1, "") end
  local row = append(s, shown) + (gap and 1 or 0)
  for i = 1, #lines do
    api.nvim_buf_set_extmark(s.console, ns, row + i - 1, 0, {
      virt_text = { { i == 1 and "› " or "  ", "StudioAccent" } }, virt_text_pos = "inline", right_gravity = false,
    })
  end
  if more > 0 then api.nvim_buf_set_extmark(s.console, ns, row + #lines, 0, { line_hl_group = "StudioMuted" }) end
  local query = vim.treesitter.query.get(s.lang, "highlights")
  if not query then return end
  local source = api.nvim_create_buf(false, true)
  api.nvim_buf_set_lines(source, 0, -1, false, lines)
  local root = vim.treesitter.get_parser(source, s.lang):parse()[1]:root()
  for id, node in query:iter_captures(root, source) do
    local name, r1, c1, r2, c2 = query.captures[id], node:range()
    if not name:find("^_") and name ~= "spell" and r2 < #lines then
      api.nvim_buf_set_extmark(s.console, ns, row + r1, c1, { end_row = row + r2, end_col = c2, hl_group = "@" .. name .. "." .. s.lang })
    end
  end
  api.nvim_buf_delete(source, { force = true })
end

local function open(win) return win and api.nvim_win_is_valid(win) end

function M.current() return panes.session end

-- Resizing the editor would scroll its text.
local function steady(action)
  local win = panes.editor
  if not open(win) then return action() end
  local view = api.nvim_win_call(win, vim.fn.winsaveview)
  action()
  if open(win) then api.nvim_win_call(win, function() vim.fn.winrestview(view) end) end
end

-- Quick runs finish before this, so nothing flashes.
local function slow(s) return s.status == "busy" and vim.uv.hrtime() - s.since > 0.19e9 end

function M.status(s)
  if s.status == "busy" and not slow(s) then return "StudioGreen", "ready" end
  if s.status == "busy" then
    local seconds = math.floor((vim.uv.hrtime() - s.since) / 1e9)
    return "StudioAccent", "running" .. (seconds > 0 and " " .. seconds .. "s" or "")
  end
  if s.status == "idle" then return "StudioGreen", "ready" end
  if s.status == "starting" then return "StudioYellow", "starting" end
  return s.status == "dead" and "StudioRed" or "StudioMuted", s.status == "dead" and "stopped" or "not started"
end

function M.label(s)
  local hl, text = M.status(s)
  return ("%%#%s#● %%#StudioMuted#%s%s · %s"):format(hl, names[s.lang] or s.lang, s.version and " " .. s.version or "", text)
end

local function draw_plot(s)
  local buf, win = s.side, panes.side
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  vim.bo[buf].modifiable = true
  api.nvim_buf_set_lines(buf, 0, -1, false, { "" })
  vim.bo[buf].modifiable = false
  local plot = s.plots[s.at]
  if s.placed then s.placed:close() s.placed = nil end
  if not open(win) then return end
  local cols, rows = api.nvim_win_get_width(win), api.nvim_win_get_height(win) - 1
  if not plot then return end
  s.placed = images.place(images.themed(plot), cols - 4, rows - 1, function(lines, width)
    if s.plots[s.at] ~= plot or panes.tab ~= "plots" then return end
    local pad = (" "):rep(math.floor((cols - width) / 2))
    local shown = {}
    for _ = 1, math.floor((rows - #lines) / 2) do table.insert(shown, { { " " } }) end
    for _, line in ipairs(lines) do table.insert(shown, vim.list_extend({ { pad } }, line)) end
    api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    api.nvim_buf_set_extmark(buf, ns, 0, 0, { virt_lines = shown })
  end)
end

local function draw_vars(s)
  local lines, marks, wide, kind, size = {}, {}, 4, 4, 1
  for _, v in ipairs(s.vars) do
    wide, kind, size = math.max(wide, vim.fn.strwidth(v.name)), math.max(kind, vim.fn.strwidth(v.type)), math.max(size, vim.fn.strwidth(v.size))
  end
  local function fill(text, width) return text .. (" "):rep(width - vim.fn.strwidth(text)) end
  for i, v in ipairs(s.vars) do
    local parts, at = { { " " .. fill(v.name, wide), "StudioName" }, { "  " .. fill(v.type, kind), "StudioType" }, { "  " .. fill(v.size, size), "StudioNumber" }, { "  " .. v.value:gsub("\n", " "), "StudioMuted" } }, 0
    lines[i] = ""
    for _, part in ipairs(parts) do
      lines[i] = lines[i] .. part[1]
      table.insert(marks, { i - 1, at, #lines[i], part[2] })
      at = #lines[i]
    end
  end
  if #lines == 0 then lines, marks = { "  No variables yet." }, { { 0, 0, 19, "StudioMuted" } } end
  vim.bo[s.side].modifiable = true
  api.nvim_buf_set_lines(s.side, 0, -1, false, lines)
  vim.bo[s.side].modifiable = false
  api.nvim_buf_clear_namespace(s.side, ns, 0, -1)
  for _, mark in ipairs(marks) do api.nvim_buf_set_extmark(s.side, ns, mark[1], mark[2], { end_col = mark[3], hl_group = mark[4] }) end
end

function M.draw_side()
  local s = panes.session
  if not s or not open(panes.side) then return end
  if panes.tab == "plots" then draw_plot(s) else
    if s.placed then s.placed:close() s.placed = nil end
    draw_vars(s)
  end
  vim.cmd.redrawstatus({ bang = true })
end

function M.tab(name)
  panes.tab = name or (panes.tab == "plots" and "variables" or "plots")
  M.draw_side()
end

function M.flip(by)
  local s = panes.session
  if not s or #s.plots == 0 then return end
  panes.tab, s.at = "plots", math.max(1, math.min(#s.plots, s.at + by))
  M.draw_side()
end

function M.float(lines, title, lang)
  local buf = api.nvim_create_buf(false, true)
  local text, wide = {}, 20
  for i, line in ipairs(lines) do
    local marks
    text[i], marks = M.plain(line)
    wide = math.max(wide, vim.fn.strdisplaywidth(text[i]))
    lines[i] = marks
  end
  api.nvim_buf_set_lines(buf, 0, -1, false, text)
  for i, marks in ipairs(lines) do
    for _, mark in ipairs(marks) do api.nvim_buf_set_extmark(buf, ns, i - 1, mark[1], { end_col = mark[2], hl_group = mark[3] }) end
  end
  vim.bo[buf].modifiable, vim.bo[buf].bufhidden = false, "wipe"
  local width, height = math.min(wide + 2, vim.o.columns - 8), math.min(#text, vim.o.lines - 8)
  local win = api.nvim_open_win(buf, true, {
    relative = "editor", style = "minimal", border = "rounded", title = " " .. title .. " ", width = width, height = height,
    row = (vim.o.lines - height) / 2 - 1, col = (vim.o.columns - width) / 2,
  })
  vim.wo[win].wrap = false
  if lang then vim.treesitter.start(buf, lang) end
  for _, key in ipairs({ "q", "<Esc>", "<leader>ro" }) do vim.keymap.set("n", key, "<cmd>close<CR>", { buffer = buf, nowait = true }) end
  return win, buf
end

function M.zoom()
  local s = panes.session
  local plot = s and s.plots[s.at]
  if not plot then return end
  local width, height = images.size(plot.path, vim.o.columns - 8, vim.o.lines - 6)
  local win, buf = M.float(vim.fn["repeat"]({ "" }, height), "Plot " .. s.at .. " of " .. #s.plots)
  api.nvim_win_set_config(win, { relative = "editor", width = width, height = height, row = (vim.o.lines - height) / 2 - 1, col = (vim.o.columns - width) / 2 })
  local image = images.place(images.themed(plot), width, height, function(lines)
    if not api.nvim_buf_is_valid(buf) then return end
    for i, line in ipairs(lines) do
      if i <= height then api.nvim_buf_set_extmark(buf, ns, i - 1, 0, { id = i, virt_text = line, virt_text_pos = "overlay" }) end
    end
  end)
  api.nvim_create_autocmd("BufWipeout", { buffer = buf, once = true, callback = function() image:close() end })
end

function M.view_variable()
  local s, row = panes.session, vim.fn.line(".")
  local v = s and panes.tab == "variables" and s.vars[row]
  if v then
    s.viewing = v.name
    M.send(s, { op = "view", name = v.name })
  end
end

local function save_plot(s)
  local plot = s.plots[s.at]
  if not plot then return end
  vim.ui.input({ prompt = "Save plot as: ", default = s.cwd .. "/plot.png", completion = "file" }, function(path)
    if not path or path == "" then return end
    path = vim.fs.normalize(path)
    if vim.uv.fs_stat(path) and vim.fn.confirm(path .. " exists. Replace it?", "&Yes\n&No", 2) ~= 1 then return end
    local ok, err = vim.uv.fs_copyfile(plot.path, path)
    -- The line the path was typed on is cleared first, and a message with it.
    vim.defer_fn(function() vim.notify(ok and "Saved " .. path or err, ok and vim.log.levels.INFO or vim.log.levels.ERROR) end, 50)
  end)
end

local function scratch(key, name)
  local buf = api.nvim_create_buf(false, true)
  -- Neovim turns an empty buffer without a name into the next file opened there.
  api.nvim_buf_set_name(buf, ("studio://%s/%s"):format(key, name))
  vim.bo[buf].bufhidden = "hide"
  vim.b[buf].studio_pane = name
  return buf
end

function M.new(opts)
  local s = vim.tbl_extend("force", {
    status = "off", plots = {}, at = 0, vars = {}, runs = {}, asks = {}, count = 0, history = {}, empty = true,
    console = scratch(opts.key, "console"), side = scratch(opts.key, "side"), input = scratch(opts.key, "input"),
  }, opts)
  vim.bo[s.console].modifiable = false
  vim.bo[s.input].filetype = "studio_input"
  vim.treesitter.start(s.input, s.lang)
  M.all[s.key] = s

  local function map(buf, mode, keys, action, desc)
    for key in keys:gmatch("%S+") do vim.keymap.set(mode, key, action, { buffer = buf, desc = desc, nowait = true }) end
  end
  map(s.side, "n", "<Tab>", function() M.tab() end, "Plots or variables")
  map(s.side, "n", "h [p", function() M.flip(-1) end, "Previous plot")
  map(s.side, "n", "l ]p", function() M.flip(1) end, "Next plot")
  map(s.side, "n", "<CR>", function() if panes.tab == "plots" then M.zoom() else M.view_variable() end end, "Look closer")
  map(s.side, "n", "s", function() save_plot(s) end, "Save plot")
  map(s.side, "n", "o", function() if s.plots[s.at] then vim.ui.open(s.plots[s.at].path) end end, "Open plot in Preview")
  map(s.side, "n", "q", M.hide_side, "Close plots and variables")
  map(s.console, "n", "q", M.hide_console, "Close the console")
  for _, buf in ipairs({ s.side, s.console, s.input }) do
    map(buf, { "n", "i" }, "<C-\\>", M.switch, "Back to the script")
    map(buf, "n", "<leader>rc", M.switch, "Back to the script")
    map(buf, "n", "<leader>rs", M.hide, "Hide the panes")
    map(buf, "n", "<leader>ri", function() M.interrupt(s) end, "Interrupt")
    map(buf, "n", "<leader>rx", function() M.restart(s) end, "Restart kernel")
    map(buf, "n", "<leader>rv", function() M.side(s, "variables") end, "Variables")
    map(buf, "n", "<leader>rp", function() M.side(s, "plots") end, "Plots")
    map(buf, "n", "<leader>rP", M.zoom, "Enlarge the plot")
  end
  map(s.console, "n", "i a A I", function() M.focus() end, "Type in the console")

  local at, draft
  local function set(text)
    local lines = vim.split(text, "\n")
    api.nvim_buf_set_lines(s.input, 0, -1, false, lines)
    api.nvim_win_set_cursor(panes.input, { #lines, #lines[#lines] })
    require("blink.cmp").hide()
  end
  local function typed() return table.concat(api.nvim_buf_get_lines(s.input, 0, -1, false), "\n") end
  -- Step through earlier code that starts like what was typed.
  local function recall(by, edge)
    return function()
      if vim.fn.line(".") ~= vim.fn.line(edge) then
        return api.nvim_feedkeys(vim.keycode(by < 0 and "<Up>" or "<Down>"), "n", false)
      end
      if not at or typed() ~= (s.history[at] or draft) then at, draft = #s.history + 1, typed() end
      local next = at + by
      while s.history[next] and not vim.startswith(s.history[next], draft) do next = next + by end
      if next < 1 or next > #s.history + 1 then return end
      at = next
      set(s.history[at] or draft)
    end
  end
  local function newline()
    local row, col = unpack(api.nvim_win_get_cursor(panes.input))
    local before = api.nvim_buf_get_lines(s.input, row - 1, row, false)[1]:sub(1, col)
    local indent = before:match("^%s*")
    if before:find(s.lang == "python" and "[:%[%({]%s*$" or "[%[%({]%s*$") then indent = indent .. (" "):rep(vim.bo[s.input].shiftwidth) end
    api.nvim_buf_set_text(s.input, row - 1, col, row - 1, col, { "", indent })
    api.nvim_win_set_cursor(panes.input, { row + 1, #indent })
  end
  -- A busy kernel can't say whether the code is complete.
  local function unfinished(code)
    if s.lang == "python" and code:match("[^\n]*$"):find("^%s+%S") or code:find(":%s*$") then return true end
    return vim.treesitter.get_string_parser(code, s.lang):parse()[1]:root():has_error()
  end
  local asking, again
  local function submit()
    if asking then again = true return end
    local code = typed()
    if not code:find("%S") then return end
    local function go()
      at = nil
      set("")
      M.run(s, code:gsub("%s+$", ""), { keep = true })
    end
    local whole = vim.fn.line(".") == vim.fn.line("$") and vim.fn.getline("."):find("^%s*$") and vim.fn.line("$") > 1
    if s.lang == "r" and vim.fn.getline("."):sub(vim.fn.col(".")):find("^}") then return newline() end
    if s.status ~= "idle" and not whole and unfinished(code) then return newline() end
    if s.status ~= "idle" or whole then return go() end
    asking = true
    M.ask(s, { op = "whole", code = code }, function(reply)
      local more = again
      asking, again = false, false
      if reply.status ~= "incomplete" then return go() end
      newline()
      if more then submit() end
    end)
  end
  local step = s.lang == "r" and 2 or 4
  vim.bo[s.input].expandtab, vim.bo[s.input].shiftwidth, vim.bo[s.input].softtabstop = true, step, step
  map(s.input, { "n", "i" }, "<CR>", submit, "Run")
  map(s.input, "i", "<S-CR>", newline, "New line")
  -- Type over a closing bracket or quote that was filled in.
  for _, key in ipairs({ ")", "]", "}", '"', "'" }) do
    vim.keymap.set("i", key, function()
      local col = vim.fn.col(".")
      return vim.fn.getline("."):sub(col, col) == key and "<C-g>U<Right>" or key
    end, { buffer = s.input, expr = true })
  end
  -- Mapped after the completion menu's own keys, so these always mean history.
  api.nvim_create_autocmd("InsertEnter", { buffer = s.input, once = true, callback = vim.schedule_wrap(function()
    map(s.input, "i", "<Up>", recall(-1, "w0"), "Earlier code")
    map(s.input, "i", "<Down>", recall(1, "w$"), "Later code")
  end) })
  map(s.input, { "n", "i" }, "<C-c>", function() M.interrupt(s) end, "Interrupt")
  map(s.input, { "n", "i" }, "<C-l>", function() M.clear(s) end, "Clear console")
  map(s.input, "n", "q", M.hide_console, "Close the console")
  api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, { buffer = s.input, callback = function()
    if panes.session == s then M.fit_input() end
  end })
  api.nvim_create_autocmd({ "InsertEnter", "InsertLeave", "WinEnter", "WinLeave" }, { buffer = s.input, callback = vim.schedule_wrap(function() M.shade() M.hint(s) end) })
  M.hint(s)
  return s
end

-- Neovim forgets a window's own colors when the focus moves, until they are set again.
function M.shade()
  if not open(panes.input) then return end
  vim.wo[panes.input].winhighlight = ""
  vim.wo[panes.input].winhighlight = "Normal:StudioInput,NormalNC:StudioInput,EndOfBuffer:StudioInput,WinBar:StudioInput,WinBarNC:StudioInput"
end

function M.hint(s)
  api.nvim_buf_clear_namespace(s.input, ns, 0, -1)
  if api.nvim_buf_line_count(s.input) > 1 or api.nvim_buf_get_lines(s.input, 0, 1, false)[1] ~= "" then return end
  local typing = api.nvim_get_current_buf() == s.input and vim.fn.mode() == "i"
  local text = typing and "Enter runs, Shift-Enter adds a line" or ("Ctrl-\\ to type %s here"):format(names[s.lang] or s.lang)
  api.nvim_buf_set_extmark(s.input, ns, 0, 0, { virt_text = { { text, "StudioHint" } }, virt_text_pos = "overlay" })
end

-- Room for the code, plus a blank row above and below it.
function M.fit_input()
  if not open(panes.input) then return end
  local s, rows = panes.session, api.nvim_win_text_height(panes.input, {}).all
  M.hint(s)
  if api.nvim_win_get_height(panes.input) == math.min(rows, 12) + 2 then return end
  steady(function() api.nvim_win_set_height(panes.input, math.min(rows, 12) + 2) end)
  if rows <= 12 then api.nvim_win_call(panes.input, function() vim.fn.winrestview({ topline = 1 }) end) end
  follow(s)
end

function M.prompt()
  if vim.v.virtnum ~= 0 or vim.v.lnum > 1 then return "   " end
  return (slow(panes.session) and "%#StudioHint#" or "%#StudioAccent#") .. " › "
end

function M.clear(s)
  vim.bo[s.console].modifiable = true
  api.nvim_buf_clear_namespace(s.console, ns, 0, -1)
  api.nvim_buf_set_lines(s.console, 0, -1, false, {})
  vim.bo[s.console].modifiable = false
  s.empty, s.partial = true, nil
end

M.rule = "%#StudioRule#%{repeat('─', winwidth(0))}"
local function look(win, bar)
  Snacks.util.wo(win, {
    number = false, relativenumber = false, signcolumn = "no", foldcolumn = "0", statuscolumn = "", cursorline = false, list = false,
    wrap = true, linebreak = false, spell = false, winfixbuf = false, fillchars = "eob: ", scrolloff = 0, winbar = bar,
    statusline = M.rule,
    winhighlight = "WinBar:StudioBar,WinBarNC:StudioBar",
  })
end

M.look = look

local function dress()
  if open(panes.side) then
    look(panes.side, "%{%v:lua.require'studio.session'.side_bar()%}")
    vim.wo[panes.side].wrap, vim.wo[panes.side].winfixwidth = false, true
  end
  if not open(panes.console) then return end
  look(panes.console, "%{%v:lua.require'studio.session'.console_bar()%}")
  look(panes.input, "%#StudioInput# ")
  -- The shaded box sets the input apart, so it needs no line above it.
  vim.wo[panes.console].statusline = "%#StudioBar# "
  vim.wo[panes.console].statuscolumn = " "
  M.shade()
  vim.wo[panes.input].winfixheight, vim.wo[panes.console].winfixheight = true, true
  vim.wo[panes.input].statuscolumn = "%{%v:lua.require'studio.session'.prompt()%}"
end

local function drop_plot()
  if panes.session and panes.session.placed then panes.session.placed:close() panes.session.placed = nil end
end

function M.swap(s)
  if panes.session == s then return end
  drop_plot()
  panes.session = s
  for _, name in ipairs({ "side", "console", "input" }) do
    if open(panes[name]) then api.nvim_win_set_buf(panes[name], s[name]) end
  end
  dress()
  follow(s)
  M.draw_side()
end

-- The window the panes go around.
local function editor()
  if not vim.b.studio_pane then panes.editor = api.nvim_get_current_win() end
  return open(panes.editor) and panes.editor
end

-- The console, along the bottom.
function M.show(s)
  if open(panes.console) then panes.session = s return end
  if not editor() then return end
  M.swap(s)
  steady(function()
    panes.console = api.nvim_open_win(s.console, false, { split = "below", win = -1, height = 4 })
    panes.input = api.nvim_open_win(s.input, false, { split = "below", win = panes.console, height = 3 })
    dress()
    M.fit()
  end)
end

-- Open plots or variables on the right, or close them when they are showing.
function M.side(s, name)
  if open(panes.side) then
    if panes.tab == name then return M.hide_side() end
    return M.tab(name)
  end
  local win = editor()
  if not win then return end
  M.swap(s)
  panes.tab = name
  panes.side = api.nvim_open_win(s.side, false, { split = "right", win = win })
  dress()
  M.fit()
end

function M.fit()
  if open(panes.side) then api.nvim_win_set_width(panes.side, math.floor(vim.o.columns * 0.4)) end
  if open(panes.console) then
    M.fit_input()
    api.nvim_win_set_height(panes.console, math.max(4, math.floor(vim.o.lines * 0.1)))
    follow(panes.session)
  end
  M.draw_side()
end

local function close(names)
  local inside = vim.b.studio_pane
  steady(function()
    for _, name in ipairs(names) do
      local win = panes[name]
      panes[name] = nil
      if open(win) then api.nvim_win_close(win, true) end
    end
  end)
  if inside and open(panes.editor) then api.nvim_set_current_win(panes.editor) end
end

function M.hide_side()
  drop_plot()
  close({ "side" })
end

function M.hide_console()
  close({ "input", "console" })
  M.draw_side()
end

-- The console and the line to type on close together.
api.nvim_create_autocmd("WinClosed", { group = api.nvim_create_augroup("StudioConsole", {}), callback = function(ev)
  local win = tonumber(ev.match)
  if win == panes.console or win == panes.input then vim.schedule(function() if open(panes.editor) then M.hide_console() end end) end
end })

function M.hide()
  drop_plot()
  close({ "input", "console", "side" })
end

function M.focus()
  if not open(panes.input) then return end
  api.nvim_set_current_win(panes.input)
  vim.cmd("startinsert!")
end

-- Jump between the script and the console, from any mode.
function M.switch(s)
  if not vim.b.studio_pane then
    M.show(s)
    panes.editor = api.nvim_get_current_win()
    return M.focus()
  end
  vim.cmd.stopinsert()
  if open(panes.editor) then api.nvim_set_current_win(panes.editor) end
end

-- A file opened from a pane belongs in the editor.
function M.evict(buf)
  local win = api.nvim_get_current_win()
  if vim.b[buf].studio_pane or api.nvim_win_get_buf(win) ~= buf or not open(panes.editor) then return end
  for _, name in ipairs({ "side", "console", "input" }) do
    if panes[name] == win then
      local cursor = api.nvim_win_get_cursor(win)
      api.nvim_win_set_buf(win, panes.session[name])
      dress()
      vim.cmd.stopinsert()
      api.nvim_set_current_win(panes.editor)
      api.nvim_win_set_buf(panes.editor, buf)
      api.nvim_win_set_cursor(panes.editor, cursor)
      return M.fit()
    end
  end
end

-- The panes go when another kind of file takes the editor's place, and come back
-- with the notebook or script.
local aside
function M.leave()
  if not M.is_open() or vim.bo.buftype ~= "" or api.nvim_win_get_config(0).relative ~= "" and not vim.w.phd_writing then return end
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do if vim.b[api.nvim_win_get_buf(win)].studio then return end end
  aside = { console = open(panes.console), side = open(panes.side) and panes.tab }
  M.hide()
end
function M.back(s)
  local was = aside
  aside = nil
  if not was then return end
  if was.console then M.show(s) end
  if was.side and not open(panes.side) then M.side(s, was.side) end
end

function M.is_open() return open(panes.console) or open(panes.side) end
function M.console_open() return open(panes.console) end

local function tabs(s)
  local function tab(id, name, label)
    return ("%%%d@v:lua.StudioTab@%%#%s# %s %%X"):format(id, open(panes.side) and panes.tab == name and "StudioTab" or "StudioMuted", label)
  end
  return tab(1, "plots", #s.plots > 0 and (open(panes.side) and ("Plots %d/%d"):format(s.at, #s.plots) or "Plots " .. #s.plots) or "Plots") .. tab(2, "variables", "Variables")
end
function M.side_bar() return panes.session and tabs(panes.session) or "" end
function M.console_bar()
  local s = panes.session
  return s and "%#StudioTab# Console " .. (open(panes.side) and "" or tabs(s)) .. "%=" .. M.label(s) .. " " or ""
end
function _G.StudioTab(id)
  local name = id == 1 and "plots" or "variables"
  if open(panes.side) then M.tab(name) else M.side(panes.session, name) end
end

local ticking = assert(vim.uv.new_timer())
local function status(s, value)
  if value == "busy" and s.status ~= "busy" then
    s.since = vim.uv.hrtime()
    ticking:start(200, 1000, vim.schedule_wrap(function()
      if s.status ~= "busy" then ticking:stop() end
      vim.cmd.redrawstatus({ bang = true })
    end))
  end
  s.status = value
  vim.cmd.redrawstatus({ bang = true })
end

local function add_plot(s, ev)
  local last = s.plots[#s.plots]
  if last and (last.path == ev.path or ev.figure and last.figure == ev.figure) then
    if last.path == ev.path then return end
    last.path, last.night = ev.path, ev.night
  else
    table.insert(s.plots, { path = ev.path, night = ev.night, figure = ev.figure })
  end
  s.at = #s.plots
  if panes.session == s then M.draw_side() end
  vim.cmd.redrawstatus({ bang = true })
end

local on = {}
function on.ready(s, ev)
  s.version = ev.version:match("^%d+%.%d+")
  status(s, next(s.runs) and "busy" or "idle")
end
function on.begin(s, ev)
  local run = s.runs[ev.id]
  if run.echo ~= false then echo(s, run.code) end
  status(s, "busy")
  if run.on then run.on(ev) end
end
function on.output(s, ev)
  local run, last = s.runs[ev.id], s.plots[#s.plots]
  if ev.kind == "image" and s.lang == "r" then ev.figure = run.redraw and last and last.figure or {} end
  if run.on then run.on(ev) end
  if ev.kind == "image" then return add_plot(s, ev) end
  if run.echo == false then return end
  if ev.kind == "error" then
    s.partial, s.printed = nil, true
    append(s, vim.split(ev.text, "\n"))
  elseif ev.text ~= "" then
    local result = not ev.raw:find('"output_type": "stream"', 1, true)
    if result then s.partial = nil end
    stream(s, ev.text .. (result and "\n" or ""))
  end
end
function on.clear(s, ev) local run = s.runs[ev.id] if run.on then run.on(ev) end end
function on.done(s, ev)
  local run = s.runs[ev.id]
  s.runs[ev.id] = nil
  if run.on then run.on(ev) end
  if not next(s.runs) then status(s, "idle") end
end
function on.vars(s, ev)
  s.vars = ev.items
  if panes.session == s and panes.tab == "variables" then M.draw_side() end
end
function on.view(s, ev) M.float(vim.split(vim.trim(ev.text), "\n"), s.viewing) end
function on.input(s, ev)
  if ev.secret then return M.send(s, { op = "input", value = vim.fn.inputsecret(ev.prompt) }) end
  vim.ui.input({ prompt = ev.prompt }, function(value) M.send(s, { op = "input", value = value or "" }) end)
end
on.complete = function(s, ev) s.asks[ev.id](ev) s.asks[ev.id] = nil end
on.whole = on.complete
on.suggest = on.complete
function on.dead(s, ev)
  append(s, vim.split("\27[31m" .. ev.text:gsub("\n", "\n\27[31m"), "\n"))
  if not M.console_open() then M.show(s) end
end

function M.start(s)
  status(s, "starting")
  local rest = ""
  s.job = vim.fn.jobstart({ python, bridge, "kernel", vim.json.encode({
    lang = s.lang, kernel = s.kernel, python = s.python, cwd = s.cwd, path = s.path, rich = s.rich, night = require("phd_writing").night, width = open(panes.console) and api.nvim_win_get_width(panes.console) - 2 or 90,
  }) }, {
    -- Neovim doesn't wait for it on exit. It stops the kernel itself once its input closes.
    detach = true,
    on_stdout = function(_, data)
      data[1] = rest .. data[1]
      rest = table.remove(data)
      for _, line in ipairs(data) do
        local ev = vim.json.decode(line, { luanil = { object = true, array = true } })
        -- A restart drops whatever was still on its way.
        if not ev.id or s.runs[ev.id] or s.asks[ev.id] then on[ev.ev](s, ev) end
      end
    end,
    on_exit = function()
      s.job = nil
      for id, run in pairs(s.runs) do
        s.runs[id] = nil
        if run.on then run.on({ ev = "done", status = "aborted" }) end
      end
      if vim.v.exiting == vim.NIL then status(s, "dead") end
    end,
  })
end

function M.send(s, message)
  if not s.job then M.start(s) end
  vim.fn.chansend(s.job, vim.json.encode(message) .. "\n")
end

function M.ask(s, message, reply)
  s.count = s.count + 1
  message.id, s.asks[s.count] = s.count, reply
  M.send(s, message)
end

-- Base R commands that draw on the plot already there.
local adds = {}
for name in ("lines points abline text legend axis title mtext polygon segments arrows rect grid box rug matlines matpoints symbols"):gmatch("%S+") do adds[name] = true end

function M.run(s, code, opts)
  s.count = s.count + 1
  local run = vim.tbl_extend("force", { code = code }, opts or {})
  s.runs[s.count] = run
  if run.echo ~= false and s.history[#s.history] ~= code then table.insert(s.history, code) end
  if s.lang == "r" and run.keep then
    run.redraw = adds[code:match("^%s*([%w.]+)%(")]
    code = (run.redraw and ".studio_draw()\n" or "") .. code .. "\n.studio_keep()"
  end
  M.send(s, { op = "run", id = s.count, code = code, keep = run.keep })
end

function M.interrupt(s) if s.job then M.send(s, { op = "interrupt" }) end end

function M.restart(s)
  if not s.job then return M.start(s) end
  for id, run in pairs(s.runs) do
    s.runs[id] = nil
    if run.on then run.on({ ev = "done", status = "aborted" }) end
  end
  s.vars = {}
  append(s, { "", "\27[30m── restarted ──" })
  M.send(s, { op = "restart" })
  status(s, "starting")
  M.draw_side()
end

return M
