-- A code studio for Python, R and notebooks, with the vault's look and keys.
local M = {}
local api = vim.api
local session, code, notebook = require("studio.session"), require("studio.code"), require("studio.notebook")
local outline = require("studio.outline")
local ticks, rules = api.nvim_create_namespace("studio.ticks"), api.nvim_create_namespace("studio.rules")
local group = api.nvim_create_augroup("Studio", {})
local langs = { python = "python", r = "r" }
local enabled = true

local function mix(from, to, amount)
  local out = "#"
  for i = 2, 6, 2 do
    local a, b = tonumber(from:sub(i, i + 1), 16), tonumber(to:sub(i, i + 1), 16)
    out = out .. ("%02x"):format(math.floor(a + (b - a) * amount + 0.5))
  end
  return out
end

local function colors()
  local t = require("phd_writing").theme()
  local light = t.paper == "#ffffff"
  local code_colors = require("phd_writing").code_palette(light and "light" or "dark")
  local hint, red, green, yellow = light and "#a9a7a2" or "#6f6f6f", light and "#c0392b" or "#f47067", light and "#2e8b57" or "#7bc58e", light and "#a66f00" or "#e2b86b"
  for name, spec in pairs({
    Bar = { bg = t.paper }, Tab = { fg = t.text, bold = true }, Text = { fg = t.text }, Muted = { fg = t.muted }, Rule = { fg = t.selection },
    Accent = { fg = t.accent, bold = true }, Code = { bg = t.code }, Input = { fg = t.text, bg = t.menu }, Hint = { fg = hint }, Cell = { fg = t.accent, bold = true, nocombine = true },
    Red = { fg = red }, Green = { fg = green }, Yellow = { fg = yellow },
    Blue = { fg = light and "#0b6e99" or "#79b8ff" }, Magenta = { fg = t.accent }, Cyan = { fg = light and "#267f99" or "#4ec9b0" },
    Name = { fg = code_colors.variable }, Type = { fg = code_colors.type }, Number = { fg = code_colors.number },
    Edge = { fg = t.accent, bg = t.code }, Head = { fg = t.muted, bold = true }, Fail = { fg = red, bold = true }, Edited = { fg = mix(yellow, hint, 0.3) },
    Fault = { bg = mix(t.code, red, 0.1) }, FaultEdge = { fg = red, bg = mix(t.code, red, 0.1) }, Fade1 = { fg = mix(t.text, t.paper, 0.3) }, Fade2 = { fg = mix(t.text, t.paper, 0.52) }, Fade3 = { fg = mix(t.text, t.paper, 0.7) },
    Pulse1 = { fg = mix(t.accent, t.code, 0.65) }, Pulse2 = { fg = mix(t.accent, t.code, 0.52) }, Pulse3 = { fg = mix(t.accent, t.code, 0.39) },
    Pulse4 = { fg = mix(t.accent, t.code, 0.26) }, Pulse5 = { fg = mix(t.accent, t.code, 0.13) }, Pulse6 = { fg = t.accent },
    Green1 = { fg = mix(green, hint, 0.3) }, Green2 = { fg = mix(green, hint, 0.55) }, Green3 = { fg = mix(green, hint, 0.8) },
  }) do api.nvim_set_hl(0, "Studio" .. name, spec) end
  for name, spec in pairs({
    WinBar = { bg = t.paper }, WinBarNC = { bg = t.paper }, WinSeparator = { fg = t.selection, bg = t.paper },
    LineNr = { fg = t.selection }, LineNrAbove = { fg = t.selection }, LineNrBelow = { fg = t.selection }, CursorLineNr = { fg = t.muted },
    SignColumn = { bg = t.paper }, FloatBorder = { fg = t.selection, bg = t.menu }, FloatTitle = { fg = t.muted, bg = t.menu },
    SnacksImageMath = { fg = t.text },
  }) do api.nvim_set_hl(0, name, spec) end
end

M.colors = colors

local function buffer_lang(buf)
  local nb = notebook.open[buf]
  return nb and nb.lang or langs[vim.bo[buf].filetype]
end
outline.lang = buffer_lang

-- The project's own Python, or the one the vault's cells use.
local function find_python(path)
  if vim.env.VIRTUAL_ENV then return vim.env.VIRTUAL_ENV .. "/bin/python" end
  for _, name in ipairs({ ".venv", "venv" }) do
    local found = vim.fs.find(name .. "/bin/python", { path = path, upward = true })[1]
    if found then return found end
  end
  return vim.env.CONDA_PREFIX and vim.env.CONDA_PREFIX .. "/bin/python" or session.python
end

-- Scripts share a console per language. Each notebook has its own.
local function get_session(buf)
  local nb, lang = notebook.open[buf], buffer_lang(buf)
  local folder = vim.fs.dirname(api.nvim_buf_get_name(buf))
  local key = nb and "notebook " .. buf or lang
  return session.all[key] or session.new({
    key = key, lang = lang, kernel = nb and nb.kernel, rich = nb ~= nil, python = find_python(folder),
    cwd = nb and folder or vim.fn.getcwd(), path = folder,
  })
end

-- The strut that sizes equations is drawn in the dark background's color.
function M.hide_strut()
  if M.strut then return end
  M.strut = true
  local transforms = require("snacks.image.doc").transforms
  local latex = transforms.latex
  transforms.latex = function(img, ctx)
    local inline = img.content and not img.content:find("^%s*%$%$") and not img.content:find("^%s*\\%[")
    latex(img, ctx)
    if notebook.open[ctx.buf] and img.content then
      -- The same math size as in notes.
      if inline then img.content = img.content:gsub("\\rule%[%-5pt%]{0%.4pt}{17pt}}", "\\rule[-3.5pt]{0.4pt}{13.5pt}}\\textstyle ", 1)
      else img.content = img.content:gsub("\\selectfont", "\\fontsize{13}{16}\\selectfont", 1) end
      img.content = img.content:gsub("{161616}", "{" .. require("phd_writing").theme().paper:sub(2):upper() .. "}", 1)
    end
  end
end

function M.bar()
  local buf = api.nvim_win_get_buf(vim.g.statusline_winid or 0)
  local name = api.nvim_buf_get_name(buf)
  local lang = buffer_lang(buf)
  local s = session.all[notebook.open[buf] and "notebook " .. buf or lang]
  return ("%%#StudioMuted#  %s / %%#StudioTab#%s%%#StudioAccent#%s%%=%s  "):format(
    vim.fs.basename(vim.fs.dirname(name)):gsub("%%", "%%%%"), vim.fs.basename(name):gsub("%%", "%%%%"), vim.bo[buf].modified and " ●" or "",
    s and not session.console_open() and session.label(s) or "")
end

-- Mark the line of a script that failed, until it is changed.
local function mark_fault(buf, start, fault)
  for _, frame in ipairs(fault.frames) do
    local at = start + frame.line - 1
    frame.code = frame.code or vim.trim(api.nvim_buf_get_lines(buf, at, at + 1, false)[1] or "")
    if frame.cell == fault.frames[1].cell and vim.trim(api.nvim_buf_get_lines(buf, at, at + 1, false)[1] or "") == frame.code then
      local id = api.nvim_buf_set_extmark(buf, ticks, at, 0, { line_hl_group = "StudioFault", invalidate = true })
      api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, { buffer = buf, callback = function()
        local row = api.nvim_buf_get_extmark_by_id(buf, ticks, id, {})[1]
        if row and vim.trim(api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or "") == frame.code then return end
        api.nvim_buf_del_extmark(buf, ticks, id)
        return true
      end })
    end
  end
end

-- Run some rows, with a tick and any one-line result beside the last of them.
-- In a notebook, longer output goes below the cell instead of to the console.
local function run_rows(first, last, keep, cell)
  local buf = api.nvim_get_current_buf()
  local s = get_session(buf)
  if not cell then session.show(s) end
  while cell and last > first and not vim.fn.getline(first):find("%S") do first = first + 1 end
  while last > first and not vim.fn.getline(last):find("%S") do last = last - 1 end
  local lines = api.nvim_buf_get_lines(buf, first - 1, last, false)
  local old = api.nvim_buf_get_extmarks(buf, ticks, { first - 1, 0 }, { last - 1, -1 }, {})
  local mark, text, several, finished = api.nvim_buf_set_extmark(buf, ticks, last - 1, 0, { invalidate = true }), "", false, false
  local fault, step, below
  if cell then step, below = notebook.step(buf, cell, first, last, mark) end
  local function show(chunks)
    for _, before in ipairs(old) do api.nvim_buf_del_extmark(buf, ticks, before[1]) end
    old = {}
    local row = api.nvim_buf_get_extmark_by_id(buf, ticks, mark, {})[1]
    if row then api.nvim_buf_set_extmark(buf, ticks, row, 0, { id = mark, hl_mode = "combine", invalidate = true, virt_text = chunks }) end
  end
  vim.defer_fn(function()
    if not finished and api.nvim_buf_is_valid(buf) then show({ { "  …", "StudioMuted" } }) end
  end, 200)
  session.run(s, table.concat(lines, "\n"), { keep = keep, echo = not cell, on = function(ev)
    if below then below(ev) end
    if ev.ev == "output" and ev.kind == "text" then text = text .. ev.text end
    fault = fault or ev.error
    if ev.ev ~= "done" or not api.nvim_buf_is_valid(buf) then return end
    finished = true
    text = session.plain(vim.trim(text))
    several = text:find("\n") or vim.fn.strwidth(text) > 60 or text:find("^%[?<")
    local sign, hl = "✓", "StudioGreen"
    if ev.status == "error" or step and step.failed then sign, hl = "✗", "StudioRed" elseif ev.status ~= "ok" then sign, hl = "–", "StudioMuted" end
    if step then return show({ { "  " .. sign, hl }, { step.beside ~= "" and " " .. step.beside or "", "StudioMuted" } }) end
    show({ { "  " .. sign, hl }, { fault and " " .. fault.name .. ": " .. fault.message:sub(1, 100) .. (#fault.message > 100 and "…" or "") or not several and text ~= "" and " " .. text or "", "StudioMuted" } })
    local row = api.nvim_buf_get_extmark_by_id(buf, ticks, mark, {})[1]
    if fault and row then mark_fault(buf, row - last + first, fault) end
  end })
end

local function run_cell(cell)
  local buf = api.nvim_get_current_buf()
  if cell.fence then
    notebook.run(buf, get_session(buf), cell)
  elseif cell.last >= cell.first then
    run_rows(cell.first, cell.last, false)
  end
end

local function run(which)
  local buf, row = api.nvim_get_current_buf(), vim.fn.line(".")
  for _, cell in ipairs(code.cells(buf, buffer_lang(buf))) do
    local start, stop = cell.fence or cell.mark or cell.first, cell.close or cell.last
    if which == "all" or row >= start and row <= stop or which == "above" and stop < row then run_cell(cell) end
  end
end

local function jump(by)
  local buf, row, target = api.nvim_get_current_buf(), vim.fn.line("."), nil
  for _, cell in ipairs(code.cells(buf, buffer_lang(buf))) do
    if by > 0 and cell.first > row then target = target or cell.first end
    if by < 0 and cell.first < row then target = cell.first end
  end
  if not target then return end
  vim.cmd("normal! m'")
  api.nvim_win_set_cursor(0, { math.min(target, vim.fn.line("$")), 0 })
end

local function run_and_step()
  run("here")
  jump(1)
end

local function run_line()
  local buf, row = api.nvim_get_current_buf(), vim.fn.line(".")
  local lang = buffer_lang(buf)
  local cell = { first = 1, last = vim.fn.line("$") }
  if notebook.open[buf] then cell = code.at(code.cells(buf, lang), row) end
  local found = cell and code.statements(buf, lang, cell) or {}
  for i, each in ipairs(found) do
    if each.last >= row then
      run_rows(each.first, each.last, true, cell.fence and cell)
      if found[i + 1] then
        local first = found[i + 1].first
        api.nvim_win_set_cursor(0, { first, vim.fn.indent(first) })
      end
      return
    end
  end
end

local function run_selection()
  local first, last = vim.fn.line("v"), vim.fn.line(".")
  api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)
  first, last = math.min(first, last), math.max(first, last)
  local buf = api.nvim_get_current_buf()
  if not notebook.open[buf] then return run_rows(first, last, true) end
  for _, cell in ipairs(code.cells(buf, buffer_lang(buf))) do
    if cell.first <= last and cell.last >= first then run_rows(math.max(first, cell.first), math.min(last, cell.last), true, cell) end
  end
end

local function new_cell()
  local buf = api.nvim_get_current_buf()
  local cell = code.at(code.cells(buf, buffer_lang(buf)), vim.fn.line("."))
  local at = cell and (cell.close or cell.last) or vim.fn.line(".")
  local lines = notebook.open[buf] and { "", "```{" .. buffer_lang(buf) .. "}", "", "```" } or { "", "# %%", "" }
  api.nvim_buf_set_lines(buf, at, at, false, lines)
  api.nvim_win_set_cursor(0, { at + 3, 0 })
  vim.cmd("startinsert")
end

local function toggle_panes()
  if session.is_open() then session.hide() else session.show(get_session(api.nvim_get_current_buf())) end
end

local function draw_rules(buf, lang)
  local cells = vim.tbl_filter(function(cell) return cell.mark end, code.cells(buf, lang))
  local drawn, same = api.nvim_buf_get_extmarks(buf, rules, 0, -1, {}), true
  for i, cell in ipairs(cells) do same = same and drawn[i] and drawn[i][2] == cell.mark - 1 end
  -- Drawing them again would redraw every line on the screen.
  if same and #drawn == #cells then return end
  api.nvim_buf_clear_namespace(buf, rules, 0, -1)
  for _, cell in ipairs(cells) do
    api.nvim_buf_set_extmark(buf, rules, cell.mark - 1, 0, { line_hl_group = "StudioCell", virt_text = { { " " .. ("─"):rep(300), "StudioRule" } }, priority = 200 })
  end
end

-- Completion and hover inside notebook cells, as in the vault. Starting them
-- takes a moment, so wait until the cursor rests or typing starts.
local rest = assert(vim.uv.new_timer())
local function r_code(buf)
  return vim.tbl_map(function(cell) return { first = cell.first, lines = api.nvim_buf_get_lines(buf, cell.first - 1, cell.last, false) } end,
    notebook.open[buf] and code.cells(buf, "r") or { { first = 1, last = -1 } })
end
local function otter(buf)
  local lang = buffer_lang(buf)
  if not langs[lang] or not code.at(code.cells(buf, lang), vim.fn.line(".")) then return end
  if lang == "r" then require("studio.names").watch(buf, r_code) end
  local otter = require("otter")
  local raft = require("otter.keeper").rafts[buf]
  if not raft or not raft.buffers[lang] then
    if lang == "python" then
      vim.lsp.config("phd_python", { settings = require("studio.pyrefly").settings(get_session(buf).python) })
    end
    otter.activate({ lang }, true, lang == "python")
    for _, namespace in pairs(require("otter.keeper").rafts[buf].diagnostics_namespaces) do require("studio.pyrefly").show(namespace) end
    return
  end
  -- Loading the notebook again leaves Otter with the text from before.
  local parser = vim.treesitter.get_parser(buf)
  if raft.parser ~= parser then
    raft.parser, raft.last_changetick = parser, nil
    require("otter.keeper").sync_raft(buf)
    vim.lsp.buf_attach_client(buf, raft.otterls.client_id)
  end
end

local function dress(buf)
  if not enabled then return end
  local win = api.nvim_get_current_win()
  if api.nvim_win_get_buf(win) ~= buf or api.nvim_win_get_config(win).relative ~= "" then return end
  require("phd_writing").look(true)
  vim.o.laststatus, vim.o.cmdheight, vim.o.ruler = 0, 0, false
  colors()
  local options = { signcolumn = "no", cursorline = false, scrolloff = 3, smoothscroll = true, winbar = "%{%v:lua.require'studio'.bar()%}", fillchars = "eob: ,lastline: ", statusline = session.rule }
  if notebook.open[buf] then
    for name, value in pairs({ number = true, numberwidth = 5, relativenumber = false, wrap = true, linebreak = true, breakindent = true, breakindentopt = "list:-1", conceallevel = 2, statuscolumn = "%{%v:lua.require'studio.notebook'.margin()%}" }) do options[name] = value end
  end
  for name, value in pairs(options) do vim.wo[win][0][name] = value end
end

local function attach(buf)
  if vim.b[buf].studio or #api.nvim_list_uis() == 0 then return end
  vim.b[buf].studio = true
  -- Looking for a bracket that has no match would hold up typing.
  vim.b[buf].matchparen_insert_timeout = 8
  local lang = buffer_lang(buf)
  local function map(keys, action, desc, mode) vim.keymap.set(mode or "n", keys, action, { buffer = buf, desc = desc }) end
  local function with(action) return function() action(get_session(buf)) end end
  map("<D-CR>", run_line, "Run line and move to the next", { "n", "i" })
  map("<D-S-CR>", function() run("here") end, "Run cell", { "n", "i" })
  map("<D-CR>", run_selection, "Run selection", "x")
  map("<leader>rl", run_line, "Run line and move to the next")
  map("<leader>rl", run_selection, "Run selection", "x")
  map("<leader>rr", function() run("here") end, "Run cell")
  map("<leader>rj", run_and_step, "Run cell and move to the next")
  map("<leader>ra", function() run("all") end, "Run everything")
  map("<leader>ru", function() run("above") end, "Run cells up to here")
  map("<leader>ri", with(session.interrupt), "Interrupt")
  map("<leader>rx", with(session.restart), "Restart kernel")
  map("<leader>rn", new_cell, "New cell below")
  map("<leader>rs", toggle_panes, "Show or hide the studio")
  map("<leader>rc", function() session.switch(get_session(buf)) end, "Type in the console")
  map("<C-\\>", function() session.switch(get_session(buf)) end, "Type in the console", { "n", "i", "x" })
  map("<leader>rv", with(function(s) session.side(s, "variables") end), "Variables")
  map("<leader>rp", with(function(s) session.side(s, "plots") end), "Plots")
  map("<leader>rP", session.zoom, "Enlarge the plot")
  map("<leader>r[", function() session.flip(-1) end, "Previous plot")
  map("<leader>r]", function() session.flip(1) end, "Next plot")
  map("<leader>ro", function()
    local cell = code.at(code.cells(buf, lang), vim.fn.line("."))
    if notebook.open[buf] and cell then notebook.show_output(buf, cell) end
  end, "Whole output")
  map("<leader>re", function()
    local cell = code.at(code.cells(buf, lang), vim.fn.line("."))
    if notebook.open[buf] and cell then notebook.clear(buf, cell) end
  end, "Erase cell output")
  map("<leader>of", outline.toggle, "Outline")
  map("<leader>ol", function() require("phd_writing").toggle() end, "Light or dark")
  map("<leader>ow", function()
    enabled = not enabled
    if enabled then return dress(buf) end
    session.hide()
    outline.on = false
    outline.close()
    vim.wo[0][0].statusline = ""
    require("phd_writing").look(false)
    vim.o.laststatus, vim.o.cmdheight, vim.o.ruler = 2, 1, true
  end, "Studio look on or off")
  map("]r", function() jump(1) end, "Next cell")
  map("[r", function() jump(-1) end, "Previous cell")

  local nb = notebook.open[buf]
  local function redraw() if nb then notebook.redraw(buf) else draw_rules(buf, lang) end end
  api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, { group = group, buffer = buf, callback = redraw })
  api.nvim_create_autocmd({ "BufWinEnter", "BufEnter" }, { group = group, buffer = buf, callback = function()
    vim.schedule(function()
      if api.nvim_get_current_buf() ~= buf then return end
      session.evict(buf)
      dress(buf)
      session.back(get_session(buf))
      require("phd_writing").fit()
      outline.sync()
      if session.is_open() then session.swap(get_session(buf)) end
    end)
  end })
  if nb then
    require("utils.fences").attach(buf)
    local links = require("studio.links")
    map("<CR>", function() links.follow(notebook.open[buf]) end, "Open link")
    map("]o", function() links.jump(notebook.open[buf], 1) end, "Next link")
    map("[o", function() links.jump(notebook.open[buf], -1) end, "Previous link")
    api.nvim_create_autocmd("WinScrolled", { group = group, buffer = buf, callback = function()
      local equations = notebook.open[buf].equations
      if equations then equations:update() end
    end })
    api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "InsertEnter", "InsertLeave" }, { group = group, buffer = buf, callback = function(ev)
      notebook.moved(buf)
      if ev.event ~= "CursorMoved" then return otter(buf) end
      rest:start(100, 0, vim.schedule_wrap(function() if api.nvim_get_current_buf() == buf then otter(buf) end end))
    end })
  else
    if lang == "r" then require("studio.names").watch(buf, r_code) end
    redraw()
    -- Longer files would otherwise show first without colors.
    if vim.treesitter.highlighter.active[buf] then vim.treesitter.get_parser(buf):parse() end
  end
  dress(buf)
  -- A tick is about the code that ran, so it goes when that code changes.
  api.nvim_buf_attach(buf, false, { on_lines = function(_, _, _, first, last, new_last)
    if last > first and new_last > first then api.nvim_buf_clear_namespace(buf, ticks, first, new_last) end
  end })
end

-- Suggest only names that start like the typed word.
local function tidy_completion()
  local match = require("studio.match")
  match.setup()
  local sources = require("blink.cmp.config").sources
  local transform = sources.transform_items
  sources.transform_items = function(ctx, items)
    items = transform(ctx, items)
    if match.python(ctx.bufnr) then return match.items(ctx, items) end
    local lang = langs[vim.bo[ctx.bufnr].filetype]
    if not lang then return items end
    if lang == "r" then return require("studio.r_menu").items(ctx, items, { ctx.bufnr }) end
    local start = ctx.line:sub(1, ctx.cursor[2]):match("([%w_]*)$"):sub(1, 1):lower()
    return vim.tbl_filter(function(item) return item.source_id ~= "lsp" or item.label:sub(1, #start):lower() == start end, items)
  end
  require("blink.cmp").add_source_provider("studio", { name = "Console", module = "studio.complete" })
  require("blink.cmp").add_source_provider("live", { name = "Session", module = "studio.live" })
  sources.per_filetype.studio_input = { "studio" }
  sources.per_filetype.python = { "lsp", "live", "path" }
  require("blink.cmp").add_filetype_source("markdown", "live")
  require("blink.cmp").add_filetype_source("r", "live")
  -- Only the kernel knows what comes after x$, and R's language server is slow to say so.
  local lib = require("blink.cmp.sources.lib")
  local enabled_ids = lib.get_enabled_provider_ids
  lib.get_enabled_provider_ids = function(mode)
    if mode ~= "cmdline" and require("studio.live").here() then return { "live" } end
    return enabled_ids(mode)
  end
end

local pyrefly = require("studio.pyrefly")
local function setup_servers()
  local function root(buf, on_dir)
    local name = api.nvim_buf_get_name(buf)
    if name == "" or name:find(".otter.", 1, true) or vim.bo[buf].buftype ~= "" then return end
    on_dir(vim.fs.root(buf, { ".git", "pyproject.toml", "DESCRIPTION" }) or vim.fs.dirname(name))
  end
  vim.lsp.config("studio_python", {
    cmd = pyrefly.cmd, filetypes = { "python" }, root_dir = root, handlers = pyrefly.handlers,
    before_init = function(params, config)
      local dir = vim.fs.dirname(api.nvim_buf_get_name(0))
      config.settings = pyrefly.settings(find_python(dir), pyrefly.mode(dir))
      params.initializationOptions = config.settings.python
    end,
    on_init = function(client)
      client.server_capabilities.semanticTokensProvider = nil
      pyrefly.show(vim.lsp.diagnostic.get_namespace(client.id))
    end,
  })
  vim.lsp.config("studio_r", {
    cmd = { "R", "--no-echo", "-e", "languageserver::run()" }, filetypes = { "r" }, root_dir = root,
    settings = { r = { lsp = { diagnostics = false } } },
    -- Saving formats with any server that can, which would restyle whole scripts.
    on_init = function(client)
      client.server_capabilities.documentFormattingProvider = false
      client.server_capabilities.colorProvider = false
      client.server_capabilities.semanticTokensProvider = nil
    end,
  })
  vim.lsp.enable({ "studio_python", "studio_r" })
end

function M.setup()
  -- Keep link addresses hidden on the cursor's line until it is edited.
  local math = require("utils.snacks_math")
  local marks = math.marks
  math.marks = function(row) return notebook.open[api.nvim_get_current_buf()] and "nc" or marks and marks(row) or "" end
  tidy_completion()
  setup_servers()
  require("studio.leet").setup(group)
  local function on(events, pattern, callback) api.nvim_create_autocmd(events, { group = group, pattern = pattern, nested = true, callback = callback }) end
  on("BufReadCmd", "*.ipynb", function(ev)
    notebook.read(ev.buf, vim.fn.fnamemodify(ev.match, ":p"))
    if not notebook.open[ev.buf] then return end
    vim.bo[ev.buf].filetype = "markdown"
    vim.bo[ev.buf].indentexpr, vim.bo[ev.buf].indentkeys = "v:lua.require'studio.notebook'.indent()", "o,O"
    vim.bo[ev.buf].formatlistpat = [[^\s*\%([-*+]\|\d\+[.)]\)\s\+]]
    attach(ev.buf)
    if not vim.treesitter.highlighter.active[ev.buf] then vim.treesitter.start(ev.buf, "markdown") end
    require("phd_writing").show_fences(ev.buf)
    require("utils.sideways").attach(ev.buf)
    vim.keymap.set({ "n", "x", "i" }, "<LeftMouse>", function()
      return "<LeftMouse>" .. require("utils.sideways").click(function(mouse)
        local nb = notebook.open[vim.fn.winbufnr(mouse.winid)]
        return unpack(nb and nb.flow and nb.flow.drawn[mouse.line] or {})
      end)
    end, { buffer = ev.buf, expr = true })
    Snacks.image.setup()
    M.hide_strut()
    local equations = require("phd_writing").prepare_images(ev.buf)
    if not equations then Snacks.image.doc.attach(ev.buf) end
    if vim.fn.getline(1):find("^[`#]") and vim.fn.line("$") > 1 then api.nvim_win_set_cursor(0, { 2, 0 }) end
    notebook.draw(ev.buf)
    if equations then
      notebook.open[ev.buf].equations, equations.span = equations, nil
      equations:update()
    end
  end)
  on("WinEnter", "*", function() vim.schedule(session.leave) end)
  on("BufWinEnter", "*", function(ev)
    vim.schedule(function()
      if not api.nvim_buf_is_valid(ev.buf) then return end
      outline.evict(ev.buf)
      session.evict(ev.buf)
      session.leave()
    end)
  end)
  on("BufWriteCmd", "*.ipynb", function(ev) notebook.write(ev.buf, vim.fn.fnamemodify(ev.match, ":p")) end)
  on("BufWipeout", "*.ipynb", function(ev) if notebook.open[ev.buf] then notebook.close(ev.buf) end end)
  on("FileType", { "python", "r" }, function(ev)
    local name = api.nvim_buf_get_name(ev.buf)
    if name ~= "" and vim.bo[ev.buf].buftype == "" and not name:find(".otter.", 1, true) then attach(ev.buf) end
  end)
  on("User", "PhdTheme", function()
    if not enabled or not next(session.all) and not vim.b.studio then return end
    colors()
    session.draw_side()
    -- Equations are images, so they have to be drawn again in the new color.
    for buf, nb in pairs(notebook.open) do
      notebook.replace_images(buf)
      notebook.decorate(buf)
      if nb.equations then nb.equations.span = nil end
      if vim.fn.exists("#snacks.image.inline." .. buf) == 1 then api.nvim_exec_autocmds("BufWinEnter", { group = "snacks.image.inline." .. buf, buffer = buf }) end
    end
  end)
  on("WinResized", "*", function()
    vim.schedule(function() for buf in pairs(notebook.open) do notebook.refit(buf) end end)
  end)
  on({ "CursorMoved", "TextChanged", "InsertLeave", "BufEnter" }, "*", function()
    if outline.is_open() then vim.schedule(outline.sync) end
  end)
  on("VimResized", "*", function() vim.schedule(session.fit) end)
  -- Closing the last file closes its panes too.
  on("QuitPre", "*", function()
    if not (session.is_open() or outline.is_open()) or vim.b.studio_pane or api.nvim_win_get_config(0).relative ~= "" then return end
    local others = vim.tbl_filter(function(win)
      return win ~= api.nvim_get_current_win() and api.nvim_win_get_config(win).relative == "" and not vim.b[api.nvim_win_get_buf(win)].studio_pane
    end, api.nvim_tabpage_list_wins(0))
    if #others == 0 then
      session.hide()
      outline.close()
    end
  end)
end

return M
