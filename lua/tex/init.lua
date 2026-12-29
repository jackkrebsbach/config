-- LaTeX source beside its PDF, which updates in place as you write.
local M = {}
local api, fn = vim.api, vim.fn
local problems = api.nvim_create_namespace("tex.problems")
local viewer = "/Applications/Positron.app/Contents/Resources/app/extensions/positron-pdf-server/pdfjs-dist"
local state = { panes = 0, status = "", hl = "StudioMuted", builds = {} }

local function theme() return require("phd_writing").theme() end
local function vimtex(expression)
  return api.nvim_buf_call(state.buf, function() return fn.eval("b:vimtex." .. expression) end)
end
local function pdf() return vimtex("compiler.get_file('pdf')") end
local function send(message) fn.chansend(state.job, vim.json.encode(message) .. "\n") end

local function status(text, hl)
  state.status, state.hl = text, hl or "StudioMuted"
  vim.cmd("redrawstatus!")
end

function M.bar()
  local buf = api.nvim_win_get_buf(vim.g.statusline_winid or 0)
  local name = api.nvim_buf_get_name(buf)
  return ("%%#StudioMuted#  %s / %%#StudioTab#%s%%#StudioAccent#%s%%=%%#%s#%s  "):format(
    fn.fnamemodify(name, ":h:t"):gsub("%%", "%%%%"), fn.fnamemodify(name, ":t"):gsub("%%", "%%%%"), vim.bo[buf].modified and " ●" or "", state.hl, state.status)
end

-- From the PDF back to its source.
local function to_source(at)
  local result = vim.system({ "synctex", "edit", "-o", ("%d:%f:%f:%s"):format(at.page, at.x, at.y, state.pdf) }, { text = true }):wait().stdout
  local file, line = result:match("Input:([^\n]+)"), tonumber(result:match("Line:(%d+)")) or 1
  file = file and vim.fs.normalize(file):gsub("/%./", "/") or state.tex
  -- TeX reads the main file, and keeps its own files, in the cache.
  local kept = vim.startswith(file, vim.fs.normalize(fn.stdpath("cache")) .. "/")
  if file == state.piped or kept then file = state.tex end
  local row, col, lines
  for _, path in ipairs({ file, state.tex }) do
    if not row then
      local buf = fn.bufnr("^" .. fn.escape(path, "[]*?{}\\") .. "$")
      lines = buf > 0 and api.nvim_buf_is_loaded(buf) and api.nvim_buf_get_lines(buf, 0, -1, false) or fn.readfile(path)
      file, row, col = path, require("tex.words").find(lines, at.near or "", at.at or 1, line)
    end
  end
  if not row then
    if kept and not result:find(state.piped or "\0", 1, true) then return end
    file, row, col = file, line, 0
  end
  if api.nvim_buf_get_name(0) ~= file then vim.cmd("silent update") vim.cmd.edit(fn.fnameescape(file)) end
  vim.cmd("normal! m'")
  api.nvim_win_set_cursor(0, { math.min(row, fn.line("$")), col })
  vim.cmd("normal! zz")
  vim.system({ "/Applications/iTerm.app/Contents/Resources/utilities/it2", "session", "focus", (vim.env.ITERM_SESSION_ID:gsub("^.*:", "")) })
end

-- From the cursor to the same place in the PDF.
local function to_pdf()
  local at, name = api.nvim_win_get_cursor(0), api.nvim_buf_get_name(0)
  local where = ("%d:%d:%s"):format(at[1], at[2] + 1, name == state.tex and state.piped or name)
  local result = vim.system({ "synctex", "view", "-i", where, "-o", state.pdf }, { text = true }):wait().stdout
  local spot = {}
  for key, value in result:gmatch("\n(%a+):([%d.-]+)") do spot[key] = spot[key] or tonumber(value) end
  send({ ["goto"] = {
    page = spot.Page, x = spot.h, y = spot.v, width = spot.W, height = spot.H,
    near = require("tex.words").around(api.nvim_buf_get_lines(0, 0, -1, false), at[1], at[2]),
  } })
end

local function show(url)
  require("phd_zotcite.beside")(url)
end

local function serve()
  local rest = ""
  state.job = fn.jobstart({ require("studio.session").python, api.nvim_get_runtime_file("lua/tex/server.py", false)[1], viewer }, {
    on_stdout = function(_, data)
      data[1] = rest .. data[1]
      rest = table.remove(data)
      for _, line in ipairs(data) do
        local event = vim.json.decode(line)
        if event.url then state.url = event.url show(event.url)
        elseif event.panes then state.panes = event.panes
        elseif event.drawn then state.drawn, state.t = vim.uv.hrtime(), event.t
        elseif event.page then to_source(event)
        elseif event.open then vim.ui.open(event.open) end
      end
    end,
  })
  send({ paper = theme().paper })
end

local function load(path)
  if path == "" or not vim.uv.fs_stat(path) then return end
  state.pdf = path
  if state.job then send({ pdf = path }) end
end

local check, errors
local function typing() return fn.mode():find("^[iR]") ~= nil end

local function report(log, piped)
  local first = check(log, piped)
  local here = first and first.name == vim.fs.basename(api.nvim_buf_get_name(state.buf))
  if first then status("✗ " .. (here and "line " or first.name .. " ") .. first.row, "StudioRed") end
  return first
end

local function latexmk()
  if not vimtex("compiler.is_running()") then vim.cmd("silent VimtexCompile") end
end

local function builder()
  local tex = vimtex("tex")
  if state.builds[tex] == nil then
    state.builds[tex] = require("tex.build").able(tex, vimtex("compiler.get_engine()")) and require("tex.build").new(tex, {
      text = function()
        local buf = fn.bufnr("^" .. fn.escape(tex, "[]*?{}\\") .. "$")
        return table.concat(buf > 0 and api.nvim_buf_is_loaded(buf) and api.nvim_buf_get_lines(buf, 0, -1, false) or fn.readfile(tex), "\n") .. "\n"
      end,
      -- Where in the main file work is going on: the cursor, or the line that pulls in this file.
      spot = function(text)
        if api.nvim_get_current_buf() ~= state.buf then return end
        local name = api.nvim_buf_get_name(state.buf)
        if name == tex then return fn.line2byte(".") end
        return text:find("\\in%a+%s*{[^}]*" .. vim.pesc(fn.fnamemodify(name, ":t:r")) .. "[^}]*}")
      end,
      started = function() state.since = vim.uv.hrtime() end,
      unable = function() state.builds[tex] = false latexmk() end,
      shown = function(path, log, piped)
        local took = (vim.uv.hrtime() - state.since) / 1e9
        -- Half-typed text is often wrong for a moment: keep the last good page,
        -- unless these are only the errors that were already there.
        state.unchecked = typing()
        if state.unchecked then
          for text, count in pairs(path and errors(fn.readfile(log)) or { [""] = 1 }) do
            if count > ((state.known or {})[text] or 0) then return end
          end
        end
        if path then state.piped = piped load(state.builds[tex]:keep(path)) end
        if state.unchecked then return end
        if not report(log, piped) then status(path and ("✓ %.2f s"):format(took) or "✗ see \\le", path and "StudioGreen" or "StudioRed") end
      end,
    }) or false
  end
  return state.builds[tex]
end

local function compile()
  local build = builder()
  if build then build:build(state.unchecked and not typing()) else latexmk() end
end

local timer = vim.uv.new_timer()
local function soon()
  if state.panes == 0 or not builder() then return end
  timer:start(10, 0, vim.schedule_wrap(function()
    if vim.bo.filetype ~= "tex" then return end
    -- The main file goes straight to TeX; the others are read from disk.
    if api.nvim_buf_get_name(0) ~= state.tex and typing() then vim.cmd("silent noautocmd update") end
    compile()
  end))
end

local still, poll = vim.uv.new_timer(), vim.uv.new_timer()
local function moved()
  if state.panes == 0 then return end
  still:start(150, 0, vim.schedule_wrap(function() if vim.bo.filetype == "tex" and builder() then builder():aim() end end))
end

-- Open the PDF, or find the cursor's place in it once it is open.
function M.preview()
  if state.panes > 0 and state.tex == vimtex("tex") then return to_pdf() end
  state.tex = vimtex("tex")
  vim.cmd("silent update")
  if not state.job then serve() elseif state.panes == 0 then show(state.url) end
  if not state.pdf then load(pdf()) end
  poll:start(1000, 1000, vim.schedule_wrap(function()
    local build = state.panes > 0 and state.builds[state.tex]
    if build then build:poll() end
  end))
  compile()
end

local package_for = {}
for package, commands in pairs({
  url = "url", hyperref = "href autoref hypersetup nameref texorpdfstring", cleveref = "cref Cref", natbib = "citet citep citeauthor citeyear",
  biblatex = "textcite parencite addbibresource printbibliography", graphicx = "includegraphics rotatebox scalebox resizebox", xcolor = "textcolor definecolor colorbox color",
  booktabs = "toprule midrule bottomrule cmidrule addlinespace", multirow = "multirow", bm = "bm", mathrsfs = "mathscr", siunitx = "SI si qty unit num",
  amsmath = "text dfrac tfrac binom eqref operatorname DeclareMathOperator boldsymbol intertext substack", amssymb = "mathbb mathfrak lesssim gtrsim checkmark square blacksquare",
  tikz = "tikz usetikzlibrary", todonotes = "todo missingfigure listoftodos", listings = "lstinputlisting lstset lstinline", subcaption = "subcaptionbox subref", enumitem = "setlist",
  mathtools = "coloneqq DeclarePairedDelimiter", physics = "dv pdv qty", dsfont = "mathds", cancel = "cancel", soul = "hl",
}) do for command in commands:gmatch("%a+") do package_for[command] = package_for[command] or package end end
package_for.qty = "siunitx"

function errors(lines)
  local all = {}
  for _, line in ipairs(lines) do
    local text = line:match("^%S.-%.%a+:%d+: (.+)")
    if text then all[text] = (all[text] or 0) + 1 end
  end
  return all
end

-- Each message goes on its own row under the line, where it always fits.
local notes = api.nvim_create_namespace("tex.messages")
local function explain(buf)
  api.nvim_buf_clear_namespace(buf, notes, 0, -1)
  if fn.mode():find("^[iR]") then return end
  local win = fn.bufwinid(buf)
  if win < 0 then return end
  local here, room = api.nvim_win_get_cursor(win)[1] - 1, api.nvim_win_get_width(win) - 10
  local all = vim.diagnostic.get(buf, { namespace = problems })
  table.sort(all, function(a, b) return a.lnum < b.lnum end)
  -- One mistake can set off many more, so only the first is always spelled out.
  local first
  for _, problem in ipairs(all) do
    local bad = problem.severity == 1
    first = first or bad and problem
    if problem == first or problem.lnum == here then
      local rows, row = {}, ""
      for word in problem.message:gmatch("%S+") do
        if #row + #word > room and row ~= "" then table.insert(rows, row) row = "" end
        row = row .. (row == "" and "" or " ") .. word
      end
      table.insert(rows, row)
      for i, text in ipairs(rows) do rows[i] = { { (i == 1 and "↑ " or "  ") .. text, bad and "DiagnosticVirtualTextError" or "DiagnosticVirtualTextWarn" } } end
      api.nvim_buf_set_extmark(buf, notes, problem.lnum, 0, { virt_lines = rows })
    end
  end
end

local function list()
  if #vim.diagnostic.get(nil, { namespace = problems }) == 0 then return status("no errors", "StudioGreen") end
  require("telescope.builtin").diagnostics({ namespace = problems })
end

-- Underline what went wrong, in the files that are open.
function check(log, piped)
  local root, found, first = vimtex("root"), {}, nil
  local lines = log ~= "" and fn.readfile(log) or {}
  local buffers = {}
  for _, buf in ipairs(api.nvim_list_bufs()) do
    if api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype == "tex" then buffers[api.nvim_buf_get_name(buf)], found[buf] = buf, {} end
  end
  local seen = {}
  local function add(buf, row, text, severity)
    -- One mistake often sets off several more on the same line.
    if severity == 1 and seen[buf .. ":" .. row] then return end
    if severity == 1 then seen[buf .. ":" .. row] = true end
    local line = api.nvim_buf_get_lines(buf, row - 1, row, false)[1] or ""
    local key = text:match("`([^']+)'") or text:match("^Unknown command (\\%a+)")
    local from, to = line:find(key or "\0", 1, true)
    table.insert(found[buf], { lnum = row - 1, col = (from or line:find("%S") or 1) - 1, end_col = to or #line, message = text, severity = severity })
  end
  for i, line in ipairs(lines) do
    local file, row, text = line:match("^(%S.-%.%a+):(%d+): (.+)")
    if file then
      local path = vim.fs.normalize(file:sub(1, 1) == "/" and file or root .. "/" .. file):gsub("/%./", "/")
      if path == piped then path = vimtex("tex") end
      -- TeX stops right after the command it doesn't know.
      if text:find("^Undefined control sequence") then
        local command = (lines[i + 1] or ""):match("\\(%a+)%s*$")
        if command then text = "Unknown command \\" .. command .. (package_for[command] and ": add \\usepackage{" .. package_for[command] .. "} at the top" or "") end
      end
      text = text:gsub("^LaTeX Error: ", "")
      first = first or { row = row, name = vim.fs.basename(path), text = text }
      if buffers[path] then add(buffers[path], tonumber(row), text, 1) end
    end
    local kind, key, at = line:match("^LaTeX Warning: (%a+) `(.-)' .*undefined on input line (%d+)")
    at = tonumber(at)
    for _, buf in pairs(kind and buffers or {}) do
      if (api.nvim_buf_get_lines(buf, at - 1, at, false)[1] or ""):find(key, 1, true) then add(buf, at, kind .. " `" .. key .. "' not found", 2) end
    end
  end
  state.known = errors(lines)
  for buf, items in pairs(found) do
    vim.diagnostic.set(problems, buf, items)
    explain(buf)
  end
  return first
end

local function dress(buf)
  local win = api.nvim_get_current_win()
  if #api.nvim_list_uis() == 0 or api.nvim_win_get_buf(win) ~= buf or api.nvim_win_get_config(win).relative ~= "" then return end
  require("phd_writing").look(true)
  require("studio").colors()
  vim.o.laststatus, vim.o.cmdheight, vim.o.ruler = 0, 0, false
  for name, value in pairs({
    signcolumn = "no", cursorline = false, wrap = true, linebreak = true, breakindent = true, smoothscroll = true, scrolloff = 3,
    winbar = "%{%v:lua.require'tex'.bar()%}", fillchars = "eob: ,lastline: ", statusline = require("studio.session").rule,
  }) do vim.wo[win][0][name] = value end
end

function M.setup()
  local group = api.nvim_create_augroup("TexPreview", {})
  local function on(events, pattern, callback) api.nvim_create_autocmd(events, { group = group, pattern = pattern, callback = callback, nested = true }) end
  vim.diagnostic.config({ signs = false, underline = true, severity_sort = true, virtual_text = false }, problems)
  on("BufEnter", "*.tex", function(ev) state.buf = ev.buf end)
  on("FileType", "tex", function(ev)
    vim.keymap.set("n", "<leader>oe", M.preview, { buffer = ev.buf, desc = "PDF beside the source" })
    vim.keymap.set("n", "<leader>ow", "<cmd>silent update | silent VimtexCompileSS<CR>", { buffer = ev.buf, desc = "Write the PDF in the project folder" })
    -- VimTeX's own list only knows about latexmk.
    vim.schedule(function() if api.nvim_buf_is_valid(ev.buf) then vim.keymap.set("n", "<localleader>le", list, { buffer = ev.buf, desc = "List of errors" }) end end)
    vim.keymap.set("n", "<leader>of", "<cmd>VimtexTocToggle<CR>", { buffer = ev.buf, desc = "Outline" })
    vim.keymap.set("n", "<leader>ol", function() require("phd_writing").toggle() end, { buffer = ev.buf, desc = "Light or dark" })
  end)
  on({ "BufWinEnter", "BufEnter" }, "*.tex", function(ev) vim.schedule(function() if api.nvim_buf_is_valid(ev.buf) then dress(ev.buf) end end) end)
  -- While the PDF is open, keep it up to date without having to save.
  on({ "TextChangedI", "TextChangedP" }, "*.tex", soon)
  on({ "CursorMoved", "InsertEnter" }, "*.tex", moved)
  on({ "CursorMoved", "InsertEnter", "InsertLeave", "WinResized" }, "*.tex", function(ev) vim.schedule(function() if api.nvim_buf_is_valid(ev.buf) then explain(ev.buf) end end) end)
  on({ "InsertLeave", "TextChanged" }, "*.tex", function()
    if state.panes == 0 then return end
    if vim.bo.modified then vim.cmd("silent update") elseif state.unchecked and builder() then compile() end
  end)
  on("BufWritePost", { "*.tex", "*.bib", "*.sty", "*.cls" }, function() if state.panes > 0 and builder() then compile() end end)
  -- latexmk: papers the fast way can't do, and the PDF for the project folder.
  on("User", "VimtexEventCompiling", function() status("compiling…") end)
  on("User", "VimtexEventCompileSuccess", function()
    report(vimtex("compiler.get_file('log')"))
    if not builder() then load(pdf()) end
    status("✓ " .. fn.fnamemodify(pdf(), ":t"), "StudioGreen")
  end)
  on("User", "VimtexEventCompileFailed", function()
    if not report(vimtex("compiler.get_file('log')")) then status("✗ see \\le", "StudioRed") end
  end)
  on("User", "VimtexEventCompileStopped", function() status("") end)
  on("VimLeavePre", "*", function() for _, build in pairs(state.builds) do if build then build:stop() end end end)
  on("User", "PhdTheme", function() if state.job then send({ paper = theme().paper }) end end)
end

return M
