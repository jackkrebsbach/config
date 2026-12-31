-- LaTeX source beside its PDF, which updates in place as you write.
local M = {}
local api, fn = vim.api, vim.fn
local problems = api.nvim_create_namespace("tex.problems")
local pane = require("tex.pane")
local state = { status = "", hl = "StudioMuted", builds = {} }

local function theme() return require("phd_writing").theme() end
local function vimtex(expression)
  return api.nvim_buf_call(state.buf, function() return fn.eval("b:vimtex." .. expression) end)
end
local function pdf() return vimtex("compiler.get_file('pdf')") end
local function send(message) fn.chansend(pane.job, vim.json.encode(message) .. "\n") end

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

local function lines_of(path)
  local buf = fn.bufnr("^" .. fn.escape(path, "[]*?{}\\") .. "$")
  return buf > 0 and api.nvim_buf_is_loaded(buf) and api.nvim_buf_get_lines(buf, 0, -1, false) or fn.readfile(path)
end

local function jump(file, row, col)
  if api.nvim_buf_get_name(0) ~= file then vim.cmd("silent update") vim.cmd.edit(fn.fnameescape(file)) end
  vim.cmd("normal! m'")
  api.nvim_win_set_cursor(0, { math.min(row, fn.line("$")), col })
  vim.cmd("normal! zz")
  vim.system({ "/Applications/iTerm.app/Contents/Resources/utilities/it2", "session", "focus", (vim.env.ITERM_SESSION_ID:gsub("^.*:", "")) })
end

-- From the PDF back to its source: TeX knows the line, and the pane then finds
-- the letter in what is written around it.
local function to_source(at)
  local result = vim.system({ "synctex", "edit", "-o", ("%d:%f:%f:%s"):format(at.page, at.x, at.y, state.pdf) }, { text = true }):wait().stdout
  local file, line = result:match("Input:([^\n]+)"), tonumber(result:match("Line:(%d+)")) or 1
  file = file and vim.fs.normalize(file):gsub("/%./", "/") or state.tex
  -- TeX reads the main file, and keeps its own files, in the cache.
  local kept = file ~= state.piped and vim.startswith(file, vim.fs.normalize(fn.stdpath("cache")) .. "/")
  if file == state.piped or kept then file = state.tex end
  local trail = { file = file, line = not kept and line, text = {}, places = {} }
  local function add(path, first, last)
    local text, rows, cols = require("tex.words").letters(lines_of(path), first, last)
    for i, letter in ipairs(text) do
      table.insert(trail.text, letter)
      table.insert(trail.places, { path, rows[i], cols[i] })
      if path == file and rows[i] <= line then trail.to = #trail.text end
      if path == file and rows[i] < line then trail.from = #trail.text end
    end
  end
  local first = require("tex.words").first
  add(file, math.max(first(lines_of(file)) or 1, kept and 1 or line - 100), kept and math.huge or line + 100)
  -- A title is often written in a file the preamble loads.
  for _, path in ipairs(state.builds[state.tex] and state.builds[state.tex].loaded or {}) do
    local top = path:find("%.tex$") and first(lines_of(path))
    if top then add(path, top, math.huge) end
  end
  state.trail = trail
  if at.words then return send({ trace = { text = table.concat(trail.text), from = not kept and (trail.from or 0) or nil, to = trail.to or 0 } }) end
  if trail.line then jump(file, line, 0) end
end

local function traced(letter)
  local trail = state.trail
  local place = trail.places[letter]
  if place then jump(unpack(place)) elseif trail.line then jump(trail.file, trail.line, 0) end
end

-- From the cursor to the same place in the PDF.
local function to_pdf(heading)
  local at, name = api.nvim_win_get_cursor(0), api.nvim_buf_get_name(0)
  local where = ("%d:%d:%s"):format(at[1], at[2] + 1, name == state.tex and state.piped or name)
  local result = vim.system({ "synctex", "view", "-i", where, "-o", state.pdf }, { text = true }):wait().stdout
  local spot = require("tex.words").around(api.nvim_buf_get_lines(0, 0, -1, false), at[1], at[2])
  spot.boxes, spot.heading = {}, heading
  for page, left, bottom, width, height in result:gmatch("Page:(%d+)\nx:[^\n]*\ny:[^\n]*\nh:([%d.-]+)\nv:([%d.-]+)\nW:([%d.-]+)\nH:([%d.-]+)") do
    table.insert(spot.boxes, { tonumber(page), tonumber(left), tonumber(bottom), tonumber(width), tonumber(height) })
  end
  send({ ["goto"] = spot })
end

-- Where each file was left, for the next time.
local files = {}
local function keep(win)
  local name = api.nvim_buf_get_name(api.nvim_win_get_buf(win))
  if not name:find("%.tex$") then return end
  local known = api.nvim_buf_call(api.nvim_win_get_buf(win), function() return fn.exists("b:vimtex") == 1 and fn.eval("b:vimtex.tex") end)
  if known then files[name] = { view = api.nvim_win_call(win, fn.winsaveview), tex = known } end
end

function pane.on(event)
  if event.at then state.at = event.at
  elseif event.drawn then state.drawn, state.t = vim.uv.hrtime(), event.t
  elseif event.page then to_source(event)
  elseif event.letter then traced(event.letter)
  elseif event.open then vim.ui.open(event.open) end
end

local function load(path, piped)
  if path == "" or not vim.uv.fs_stat(path) then return end
  state.pdf, state.piped = path, piped
  if pane.job then send({ pdf = path }) end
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
    if not require("tex.build").whole(tex) then return end
    state.builds[tex] = require("tex.build").able(tex, vimtex("compiler.get_engine()")) and require("tex.build").new(tex, {
      text = function()
        return table.concat(lines_of(tex), "\n") .. "\n"
      end,
      -- Where in the main file work is going on: the cursor, or the line that pulls in this file.
      spot = function(text)
        if api.nvim_get_current_buf() ~= state.buf then return end
        local name = api.nvim_buf_get_name(state.buf)
        if name == tex then return fn.line2byte(".") end
        return text:find("\\in%a+%s*{[^}]*" .. vim.pesc(fn.fnamemodify(name, ":t:r")) .. "[^}]*}")
      end,
      blank = function() return not state.pdf end,
      -- Errors aren't reported while typing.
      unsure = function() return state.unchecked and not typing() end,
      started = function() state.since = vim.uv.hrtime() end,
      unable = function() state.builds[tex] = false latexmk() end,
      shown = function(path, log, piped, problem)
        local took = (vim.uv.hrtime() - state.since) / 1e9
        -- Half-typed text is often wrong for a moment: keep the last good page,
        -- unless these are only the errors that were already there.
        state.unchecked = typing()
        if state.unchecked then
          for text, count in pairs(path and errors(fn.readfile(log)) or { [""] = 1 }) do
            if count > ((state.known or {})[text] or 0) then return end
          end
        end
        if path then load(state.builds[tex]:keep(path), piped) end
        if state.unchecked then return end
        if report(log, piped) then return end
        if problem then return status("✗ references: " .. problem, "StudioRed") end
        status(path and ("✓ %.2f s"):format(took) or "✗ see \\le", path and "StudioGreen" or "StudioRed")
      end,
    }) or false
  end
  return state.builds[tex]
end

local function compile()
  local build = builder()
  if build then build:build() elseif build == false then latexmk() else status("no \\begin{document} yet") end
end

local timer = vim.uv.new_timer()
local function soon()
  if pane.panes == 0 or not builder() then return end
  timer:start(10, 0, vim.schedule_wrap(function()
    if vim.bo.filetype ~= "tex" then return end
    -- The main file goes straight to TeX; the others are read from disk.
    if api.nvim_buf_get_name(0) ~= state.tex and typing() then vim.cmd("silent noautocmd update") end
    compile()
  end))
end

local still, poll = vim.uv.new_timer(), vim.uv.new_timer()
local function moved()
  if pane.panes == 0 then return end
  still:start(150, 0, vim.schedule_wrap(function() if vim.bo.filetype == "tex" and builder() then builder():aim() end end))
end

-- Open the PDF, or find the cursor's place in it once it is open.
function M.preview()
  local new = state.tex ~= vimtex("tex")
  if pane.panes > 0 and not new then return to_pdf() end
  vim.cmd("silent update")
  pane.show()
  if new then
    local before = pane.last().papers[vimtex("tex")] or {}
    state.tex, state.pdf, state.at = vimtex("tex"), nil, before.at
    send({ paper = theme().paper })
    send({ at = before.at or { paper = state.tex } })
    load(before.pdf or pdf(), before.piped)
  end
  poll:start(1000, 1000, vim.schedule_wrap(function()
    local build = pane.panes > 0 and state.builds[state.tex]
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
  if #vim.diagnostic.get(nil, { namespace = problems }) == 0 then return state.hl ~= "StudioRed" and status("no errors", "StudioGreen") end
  require("telescope.builtin").diagnostics({ namespace = problems })
end

local function hint(key)
  if key:find(",") then return [[: \ref takes one label, \cref{a,b} takes several]] end
  return key:find("^%s") and ": leave out the space after the comma" or ""
end

-- A } that never comes swallows what follows. TeX only shows the start of that.
local function unclosed(swallowed, buffers)
  local cut = swallowed:find("\\ETC.", 1, true)
  local function letters(text) return (text:gsub("[^%w]", "")) end
  local want = letters(swallowed:gsub("\\par .*", ""):gsub("\\ETC%.", "")):sub(1, 60)
  for path, buf in pairs(want ~= "" and buffers or {}) do
    local text = table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n") .. "\n\n"
    for at in text:gmatch("(){") do
      local after = letters(text:sub(at, at + 300):match("^(.-)\n%s*\n") or text:sub(at, at + 300)):sub(1, 60)
      if after == want or cut and vim.startswith(after, want) then
        return path, select(2, text:sub(1, at):gsub("\n", "")) + 1, text:sub(1, at):match("\\%a+%*?{$") or "{"
      end
    end
  end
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
  local swallowed, absent
  for i, line in ipairs(lines) do
    local file, row, text = line:match("^(%S.-%.%a+):(%d+): (.+)")
    absent = absent or line:match("^! LaTeX Error: (File `.-' not found)")
    if line:find("^Runaway argument") then swallowed = lines[i + 1] end
    if swallowed and (line:find("File ended", 1, true) or line:find("Paragraph ended", 1, true)) then
      local path, at, start = unclosed(swallowed, buffers)
      if path then file, row, text = path, at, "Missing }: `" .. start .. "' is never closed" end
      swallowed = nil
    elseif not first and line:find("no legal \\end found", 1, true) then
      file, row, text = vimtex("tex"), #lines_of(vimtex("tex")), "\\end{document} is missing"
    end
    if file and not text:find("^ ==> Fatal error") then
      local path = vim.fs.normalize(file:sub(1, 1) == "/" and file or root .. "/" .. file):gsub("/%./", "/")
      if path == piped then path = vimtex("tex") end
      if absent and text:find("^Emergency stop") then
        -- TeX has read on a little before it stops.
        local source, name = lines_of(path), absent:match("`(.-)%.?%a*'")
        for at = row, math.max(1, row - 5), -1 do if (source[at] or ""):find(name, 1, true) then row = at break end end
        text = absent
      end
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
      if (api.nvim_buf_get_lines(buf, at - 1, at, false)[1] or ""):find(key, 1, true) then add(buf, at, kind .. " `" .. key .. "' not found" .. hint(key), 2) end
    end
  end
  state.known = errors(lines)
  for buf, items in pairs(found) do
    vim.diagnostic.set(problems, buf, items)
    explain(buf)
  end
  return first
end

-- Into the outline, at the section under the cursor.
local function outline()
  if fn.eval("b:vimtex.toc.is_open()") == 0 then return vim.cmd("call b:vimtex.toc.open()") end
  vim.cmd([[
    let b:vimtex.toc.calling_file = expand("%:p")
    let b:vimtex.toc.calling_line = line(".")
    call b:vimtex.toc.goto()
    call b:toc.get_entries(1)
    call vimtex#pos#set_cursor(b:toc.get_closest_index())
  ]])
end

-- Smaller letters than elsewhere, to see as much of the source as on Overleaf.
local small = 13
local function dress(buf)
  local win = api.nvim_get_current_win()
  if #api.nvim_list_uis() == 0 or api.nvim_win_get_buf(win) ~= buf or api.nvim_win_get_config(win).relative ~= "" then return end
  require("phd_writing").look(true, small)
  require("studio").colors()
  vim.o.laststatus, vim.o.cmdheight, vim.o.ruler = 0, 0, false
  for name, value in pairs({
    signcolumn = "no", cursorline = false, wrap = true, linebreak = true, breakindent = true, smoothscroll = true, scrolloff = 3, spell = vim.bo[buf].filetype == "tex",
    winbar = "%{%v:lua.require'tex'.bar()%}", fillchars = "eob: ,lastline: ", statusline = require("studio.session").rule,
  }) do vim.wo[win][0][name] = value end
  local view = vim.b.tex_view
  vim.b.tex_view = nil
  local function back() if view and api.nvim_get_current_buf() == buf and view.lnum == fn.line(".") then fn.winrestview(view) end end
  back()
  vim.schedule(function() require("phd_writing").fit() back() end)
end

-- A paper's other files keep its letters.
local paper = { tex = true, bib = true, sty = true, cls = true }

function M.setup()
  local group = api.nvim_create_augroup("TexPreview", {})
  local function on(events, pattern, callback) api.nvim_create_autocmd(events, { group = group, pattern = pattern, callback = callback, nested = true }) end
  vim.diagnostic.config({ signs = false, underline = true, severity_sort = true, virtual_text = false }, problems)
  on("BufEnter", "*.tex", function(ev) state.buf = ev.buf end)
  -- VimTeX would ask which paper a bibliography belongs to, and wait.
  on({ "BufReadPre", "BufReadPost" }, "*.bib", function(ev) vim.g.vimtex_main_choose_first = ev.event == "BufReadPre" and 1 or 0 end)
  -- Open where it was left, with the PDF if that was open.
  on("BufReadPost", "*.tex", function(ev)
    if #api.nvim_list_uis() == 0 or ev.buf ~= api.nvim_get_current_buf() or vim.b.tex_opened then return end
    local name = api.nvim_buf_get_name(ev.buf)
    vim.b.tex_opened, vim.b.tex_view = true, (files[name] or pane.last().files[name] or {}).view
    if vim.b.tex_view then fn.winrestview(vim.b.tex_view) end
    if not vim.env.ITERM_SESSION_ID or not pane.left(name) or pane.left(name) == state.tex then return end
    if not pane.job then vim.g.asked_small = { vim.o.columns, vim.o.lines, pane.start() } end
    local function reopen() if api.nvim_get_current_buf() == ev.buf and pane.open then M.preview() end end
    if vim.v.vim_did_enter == 1 then return vim.schedule(reopen) end
    api.nvim_create_autocmd("VimEnter", { once = true, callback = function() vim.schedule(reopen) end })
  end)
  on("BufWinLeave", "*.tex", function(ev) if ev.buf == api.nvim_get_current_buf() then keep(0) end end)
  on("BufWinLeave", "*.bib", function(ev) if ev.buf == api.nvim_get_current_buf() then vim.b.bib_view = fn.winsaveview() end end)
  require("tex.spell").setup()
  on("FileType", "tex", function(ev)
    require("tex.spell").attach(ev.buf)
    vim.keymap.set("n", "<leader>oe", M.preview, { buffer = ev.buf, desc = "PDF beside the source" })
    vim.keymap.set("n", "<leader>ow", function()
      vim.cmd("silent update")
      status("writing the PDF…")
      vim.cmd("silent VimtexCompileSS")
    end, { buffer = ev.buf, desc = "Write the PDF in the project folder" })
    -- VimTeX's own list only knows about latexmk.
    vim.schedule(function() if api.nvim_buf_is_valid(ev.buf) then vim.keymap.set("n", "<localleader>le", list, { buffer = ev.buf, desc = "List of errors" }) end end)
    vim.keymap.set("n", "<leader>of", outline, { buffer = ev.buf, desc = "Outline" })
    -- VimTeX closes a delimiter with ]]. Brackets that are already there come first.
    vim.keymap.set("i", "]]", function()
      local over = api.nvim_get_current_line():sub(fn.col(".")):match("^%]%]?")
      return over and ("<C-g>U<Right>"):rep(#over) .. ("]"):rep(2 - #over) or "<Plug>(vimtex-delim-close)"
    end, { buffer = ev.buf, expr = true, remap = true })
    vim.keymap.set("n", "<leader>ol", function() require("phd_writing").toggle() end, { buffer = ev.buf, desc = "Light or dark" })
  end)
  on("User", "VimtexEventTocActivated", function()
    vim.cmd("normal! zt")
    if pane.panes > 0 and state.tex == vimtex("tex") then to_pdf(true) end
  end)
  on("User", "VimtexEventTocCreated", function()
    vim.keymap.set("n", "q", "<cmd>call win_gotoid(b:toc.winid_prev)<CR>", { buffer = true, nowait = true, desc = "Back to the text" })
    vim.keymap.set("n", "<Esc>", "<cmd>call win_gotoid(b:toc.winid_prev)<CR>", { buffer = true, nowait = true, desc = "Back to the text" })
    vim.keymap.set("n", "<leader>of", "<cmd>call b:toc.close()<CR>", { buffer = true, desc = "Hide outline" })
    -- VimTeX's Space acts at once, so <leader>of would never be reached.
    vim.keymap.set("n", "<Space>", "<cmd>call b:toc.activate_current(0)<CR>", { buffer = true, desc = "Go there" })
  end)
  -- Closing the text closes its outline too.
  on("QuitPre", "*.tex", function()
    local outlines, others = {}, 0
    for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
      if vim.bo[api.nvim_win_get_buf(win)].filetype == "vimtex-toc" then table.insert(outlines, win)
      elseif api.nvim_win_get_config(win).relative == "" and win ~= api.nvim_get_current_win() then others = others + 1 end
    end
    if others == 0 then for _, win in ipairs(outlines) do api.nvim_win_close(win, true) end end
  end)
  on({ "BufWinEnter", "BufEnter" }, { "*.tex", "*.bib" }, function(ev)
    -- Everything before the first redraw, so no color or row changes after it.
    local colors = vim.treesitter.highlighter.active[ev.buf]
    if colors then colors.tree:parse() end
    local floating = api.nvim_win_get_config(0).relative ~= ""
    if ev.buf ~= api.nvim_get_current_buf() or floating and not vim.w.phd_writing then return end
    local left = (files[ev.file ~= "" and api.nvim_buf_get_name(ev.buf)] or {}).view or vim.b.bib_view
    if ev.event == "BufWinEnter" and left and fn.line(".") == 1 then fn.winrestview(left) end
    state.small = true
    require("phd_writing").resize(small)
    -- A note's floating window has to close first.
    if not floating then return dress(ev.buf) end
    vim.schedule(function() if api.nvim_buf_is_valid(ev.buf) then dress(ev.buf) end end)
  end)
  on("BufEnter", "*", function(ev)
    if not state.small or vim.bo.buftype ~= "" and not vim.b.studio or ev.file == "" or paper[fn.fnamemodify(ev.file, ":e")] then return end
    for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
      if vim.bo[api.nvim_win_get_buf(win)].filetype == "tex" then return end
    end
    state.small = false
    require("phd_writing").resize()
    vim.schedule(function() if not vim.b.studio then require("phd_writing").fit() end end)
  end)
  -- While the PDF is open, keep it up to date without having to save.
  on({ "TextChangedI", "TextChangedP" }, "*.tex", soon)
  on({ "CursorMoved", "InsertEnter" }, "*.tex", moved)
  on({ "CursorMoved", "InsertEnter", "InsertLeave", "WinResized" }, "*.tex", function(ev) vim.schedule(function() if api.nvim_buf_is_valid(ev.buf) then explain(ev.buf) end end) end)
  on({ "InsertLeave", "TextChanged" }, "*.tex", function()
    if pane.panes == 0 then return end
    if vim.bo.modified then vim.cmd("silent update") elseif state.unchecked and builder() then compile() end
  end)
  on("BufWritePost", { "*.tex", "*.bib", "*.sty", "*.cls" }, function() if pane.panes > 0 and builder() then compile() end end)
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
  on("VimLeavePre", "*", function()
    for _, win in ipairs(api.nvim_list_wins()) do keep(win) end
    if next(files) and #api.nvim_list_uis() > 0 then pane.save(files, state.tex, { open = pane.open, at = state.at, pdf = state.pdf, piped = state.piped }) end
  end)
  on("VimLeavePre", "*", function() for _, build in pairs(state.builds) do if build then build:stop() end end end)
  on("User", "PhdTheme", function() if pane.job then send({ paper = theme().paper }) end end)
end

return M
