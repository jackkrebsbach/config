-- A code studio for Python, R and notebooks, with the vault's look and keys.
local M = {}
local api = vim.api
local session, code, notebook = require("studio.session"), require("studio.code"), require("studio.notebook")
local outline = require("studio.outline")
local ticks, rules = api.nvim_create_namespace("studio.ticks"), api.nvim_create_namespace("studio.rules")
local group = api.nvim_create_augroup("Studio", {})
local langs = { python = "python", r = "r" }
local enabled = true

local function colors()
  local t = require("phd_writing").theme()
  local light = t.paper == "#ffffff"
  for name, spec in pairs({
    Bar = { bg = t.paper }, Tab = { fg = t.text, bold = true }, Text = { fg = t.text }, Muted = { fg = t.muted }, Rule = { fg = t.selection },
    Accent = { fg = t.accent, bold = true }, Code = { bg = t.code }, Input = { fg = t.text, bg = t.menu }, Hint = { fg = light and "#a9a7a2" or "#6f6f6f" }, Cell = { fg = t.accent, bold = true },
    Red = { fg = light and "#c0392b" or "#f47067" }, Green = { fg = light and "#2e8b57" or "#7bc58e" }, Yellow = { fg = light and "#a66f00" or "#e2b86b" },
    Blue = { fg = light and "#0b6e99" or "#79b8ff" }, Magenta = { fg = t.accent }, Cyan = { fg = light and "#267f99" or "#4ec9b0" },
    Name = { fg = light and "#001080" or "#9CDCFE" }, Type = { fg = light and "#267F99" or "#4EC9B0" }, Number = { fg = light and "#098658" or "#B5CEA8" },
  }) do api.nvim_set_hl(0, "Studio" .. name, spec) end
  for name, spec in pairs({
    WinBar = { bg = t.paper }, WinBarNC = { bg = t.paper }, WinSeparator = { fg = t.selection, bg = t.paper },
    LineNr = { fg = t.selection }, LineNrAbove = { fg = t.selection }, LineNrBelow = { fg = t.selection }, CursorLineNr = { fg = t.muted },
    SignColumn = { bg = t.paper }, FloatBorder = { fg = t.selection, bg = t.menu }, FloatTitle = { fg = t.muted, bg = t.menu },
    SnacksImageMath = { fg = t.text },
    DiagnosticUnderlineError = { undercurl = true, sp = light and "#E51400" or "#F14C4C" }, DiagnosticUnderlineWarn = { undercurl = true, sp = light and "#BF8803" or "#CCA700" },
    DiagnosticUnderlineHint = {}, DiagnosticUnnecessary = { fg = t.muted },
    DiagnosticVirtualTextError = { fg = light and "#c0392b" or "#f47067" }, DiagnosticVirtualTextWarn = { fg = light and "#a66f00" or "#e2b86b" },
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

-- Run some rows, with a tick and any one-line result beside the last of them.
local function run_rows(first, last, keep)
  local buf = api.nvim_get_current_buf()
  local s = get_session(buf)
  session.show(s)
  while last > first and not vim.fn.getline(last):find("%S") do last = last - 1 end
  local lines = api.nvim_buf_get_lines(buf, first - 1, last, false)
  local old = api.nvim_buf_get_extmarks(buf, ticks, { first - 1, 0 }, { last - 1, -1 }, {})
  local mark, text, several, finished = api.nvim_buf_set_extmark(buf, ticks, last - 1, 0, { invalidate = true }), "", false, false
  local function show(chunks)
    for _, before in ipairs(old) do api.nvim_buf_del_extmark(buf, ticks, before[1]) end
    old = {}
    local row = api.nvim_buf_get_extmark_by_id(buf, ticks, mark, {})[1]
    if row then api.nvim_buf_set_extmark(buf, ticks, row, 0, { id = mark, hl_mode = "combine", invalidate = true, virt_text = chunks }) end
  end
  vim.defer_fn(function()
    if not finished and api.nvim_buf_is_valid(buf) then show({ { "  …", "StudioMuted" } }) end
  end, 200)
  session.run(s, table.concat(lines, "\n"), { keep = keep, on = function(ev)
    if ev.ev == "output" and ev.kind == "text" then text = text .. ev.text end
    if ev.ev ~= "done" or not api.nvim_buf_is_valid(buf) then return end
    finished = true
    text = session.plain(vim.trim(text))
    several = text:find("\n") or vim.fn.strwidth(text) > 60 or text:find("^%[?<")
    local sign, hl = "✓", "StudioGreen"
    if ev.status == "error" then sign, hl = "✗", "StudioRed" elseif ev.status ~= "ok" then sign, hl = "–", "StudioMuted" end
    show({ { "  " .. sign, hl }, { not several and text ~= "" and " " .. text or "", "StudioMuted" } })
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
      run_rows(each.first, each.last, true)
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
  run_rows(math.min(first, last), math.max(first, last), true)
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
  api.nvim_buf_clear_namespace(buf, rules, 0, -1)
  for _, cell in ipairs(code.cells(buf, lang)) do
    if cell.mark then
      api.nvim_buf_set_extmark(buf, rules, cell.mark - 1, 0, { line_hl_group = "StudioCell", virt_text = { { " " .. ("─"):rep(300), "StudioRule" } }, priority = 200 })
    end
  end
end

-- Completion and hover inside notebook cells, as in the vault.
local function otter(buf)
  local lang = buffer_lang(buf)
  if not langs[lang] or not code.at(code.cells(buf, lang), vim.fn.line(".")) then return end
  local otter = require("otter")
  local raft = require("otter.keeper").rafts[buf]
  if not raft or not raft.buffers[lang] then
    if lang == "python" then
      vim.lsp.config("phd_python", { settings = require("studio.pyrefly").settings(get_session(buf).python) })
    end
    otter.activate({ lang }, true, lang == "python")
    for _, namespace in pairs(require("otter.keeper").rafts[buf].diagnostics_namespaces) do require("studio.pyrefly").show(namespace) end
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
    for name, value in pairs({ number = false, relativenumber = false, wrap = true, linebreak = true, breakindent = true, conceallevel = 2, statuscolumn = "%{%v:lua.require'studio.notebook'.margin()%}" }) do options[name] = value end
  end
  for name, value in pairs(options) do vim.wo[win][0][name] = value end
end

local function attach(buf)
  if vim.b[buf].studio or #api.nvim_list_uis() == 0 then return end
  vim.b[buf].studio = true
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
  local function redraw() if nb then notebook.decorate(buf) else draw_rules(buf, lang) end end
  api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, { group = group, buffer = buf, callback = redraw })
  api.nvim_create_autocmd({ "BufWinEnter", "BufEnter" }, { group = group, buffer = buf, callback = function()
    vim.schedule(function()
      if api.nvim_get_current_buf() ~= buf then return end
      session.evict(buf)
      dress(buf)
      outline.sync()
      if session.is_open() then session.swap(get_session(buf)) end
    end)
  end })
  if nb then
    local links = require("studio.links")
    map("<CR>", function() links.follow(notebook.open[buf]) end, "Open link")
    map("]o", function() links.jump(notebook.open[buf], 1) end, "Next link")
    map("[o", function() links.jump(notebook.open[buf], -1) end, "Previous link")
    api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "InsertEnter", "InsertLeave" }, { group = group, buffer = buf, callback = function()
      notebook.moved(buf)
      otter(buf)
    end })
  else
    redraw()
  end
  dress(buf)
  -- A tick is about the code that ran, so it goes when that code changes.
  api.nvim_buf_attach(buf, false, { on_lines = function(_, _, _, first, last, new_last)
    if last > first and new_last > first then api.nvim_buf_clear_namespace(buf, ticks, first, new_last) end
  end })
end

-- Suggest what VS Code would: names that start like the typed word, without
-- R's internal methods or deprecated names, and with whole packages last.
local function tidy_completion()
  local match = require("studio.match")
  match.setup()
  local sources, methods = require("blink.cmp.config").sources, nil
  local transform, kinds = sources.transform_items, vim.lsp.protocol.CompletionItemKind
  local function find_methods()
    methods = {}
    local text = [[for (p in c("base", "stats", "utils", "graphics")) for (n in grep(".", getNamespaceExports(p), fixed = TRUE, value = TRUE))
      if (isS3method(n, envir = asNamespace(p))) cat(n, "\n", sep = "")]]
    vim.system({ "Rscript", "--vanilla", "-e", text }, { text = true }, function(result)
      for name in result.stdout:gmatch("[^\n]+") do methods[name] = true end
    end)
  end
  sources.transform_items = function(ctx, items)
    items = transform(ctx, items)
    if match.python(ctx.bufnr) then return match.items(ctx, items) end
    local lang = langs[vim.bo[ctx.bufnr].filetype]
    if not lang then return items end
    local r, line = lang == "r", ctx.line:sub(1, ctx.cursor[2])
    if r and not methods then find_methods() end
    local start = line:match(r and "([%w._]*)$" or "([%w_]*)$"):sub(1, 1):lower()
    local loading = r and (line:find("library%([%w._]*$") or line:find("require%([%w._]*$"))
    return vim.tbl_filter(function(item)
      if item.source_id ~= "lsp" then return true end
      if loading and item.kind ~= kinds.Module then return false end
      if r and item.kind == kinds.Module and not loading then item.score_offset = -20 end
      return item.label:sub(1, #start):lower() == start and not (r and (methods[item.label] or item.label:find("%w_$")))
    end, items)
  end
  require("blink.cmp").add_source_provider("studio", { name = "Console", module = "studio.complete" })
  require("blink.cmp").add_source_provider("live", { name = "Session", module = "studio.live" })
  sources.per_filetype.studio_input = { "studio" }
  sources.per_filetype.python = { "lsp", "live", "path" }
  sources.per_filetype.markdown = { inherit_defaults = true, "live" }
end

local pyrefly = require("studio.pyrefly")
local function setup_servers()
  local function root(buf, on_dir)
    local name = api.nvim_buf_get_name(buf)
    if name == "" or name:find(".otter.", 1, true) or vim.bo[buf].buftype ~= "" then return end
    on_dir(vim.fs.root(buf, { ".git", "pyproject.toml", "DESCRIPTION" }) or vim.fs.dirname(name))
  end
  vim.lsp.config("studio_python", {
    cmd = pyrefly.cmd, filetypes = { "python" }, root_dir = root,
    before_init = function(params, config)
      config.settings = pyrefly.settings(find_python(vim.fs.dirname(api.nvim_buf_get_name(0))))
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
    attach(ev.buf)
    if not vim.treesitter.highlighter.active[ev.buf] then vim.treesitter.start(ev.buf, "markdown") end
    require("phd_writing").show_fences(ev.buf)
    -- Lines hidden before that would stay hidden, along with their output.
    api.nvim_buf_clear_namespace(ev.buf, api.nvim_create_namespace("nvim.treesitter.highlighter"), 0, -1)
    Snacks.image.setup()
    M.hide_strut()
    Snacks.image.doc.attach(ev.buf)
    notebook.draw(ev.buf)
    if vim.fn.getline(1):find("^[`#]") and vim.fn.line("$") > 1 then api.nvim_win_set_cursor(0, { 2, 0 }) end
    -- Wait for iTerm to change the font, which changes the number of columns.
    vim.defer_fn(function()
      if api.nvim_get_current_buf() == ev.buf and enabled then session.show(get_session(ev.buf)) end
    end, 400)
  end)
  on("BufWinEnter", "*", function(ev)
    vim.schedule(function()
      if not api.nvim_buf_is_valid(ev.buf) then return end
      outline.evict(ev.buf)
      session.evict(ev.buf)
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
    for buf in pairs(notebook.open) do
      notebook.draw_titles(buf)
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
