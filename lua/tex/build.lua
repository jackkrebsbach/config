-- Fast compiles for the preview. Everything is written to the cache; the
-- project folder is left alone.
--
-- TeX reads the paper through a named pipe, so it can start before you type: a
-- waiting process has already typeset everything above the cursor, and a change
-- only costs what comes after it.
local M = {}
M.__index = M
local fn, uv = vim.fn, vim.uv
local env = { max_print_line = "100000", MKTEXPK = "0", MKTEXTFM = "0" }
local ahead = 2

local function read(path)
  local file = io.open(path, "rb")
  if not file then return "" end
  local text = file:read("*a")
  file:close()
  return text
end
local function write(path, text)
  local file = assert(io.open(path, "wb"))
  file:write(text)
  file:close()
end
local function stamp(path)
  local stat = uv.fs_stat(path)
  return stat and ("%s:%d.%d;"):format(path, stat.mtime.sec, stat.mtime.nsec) or path .. ":none;"
end
local function body(text)
  local _, last = text:find("\n%s*\\begin{document}[^\n]*\n")
  return last
end

-- `on` has text(), spot(), started(), shown(folder, log, piped), and unable().
function M.new(tex, on)
  local self = setmetatable({ tex = tex, root = vim.fs.dirname(tex), name = vim.fs.basename(tex), on = on }, M)
  self.dir = fn.stdpath("cache") .. "/tex/" .. fn.sha256(tex):sub(1, 16)
  self.map, self.store, self.inputs, self.free, self.waiting, self.sizes = self.dir .. "/fonts.map", {}, {}, {}, {}, {}
  fn.delete(self.dir .. "/png", "rf")
  self.folders = { "" }
  for folder in read(tex):gmatch("\\include%s*{([^}]+)/[^/}]*}") do table.insert(self.folders, "/" .. folder) end
  fn.mkdir(self.dir .. "/notes", "p")
  for path in vim.fs.dir(self.dir .. "/notes", { depth = 4 }) do
    if fn.isdirectory(self.dir .. "/notes/" .. path) == 0 then self.store[path] = read(self.dir .. "/notes/" .. path) end
  end
  for i = 1, ahead + 4 do
    local slot = self.dir .. "/" .. i
    for _, folder in ipairs(self.folders) do fn.mkdir(slot .. folder, "p") fn.mkdir(self.dir .. "/notes" .. folder, "p") end
    os.remove(slot .. "/" .. self.name)
    vim.system({ "mkfifo", slot .. "/" .. self.name }):wait()
    table.insert(self.free, slot)
  end
  write(self.dir .. "/fast.tex", ([[
\pdfcompresslevel0 \pdfobjcompresslevel0
\catcode`\@=11
\def\fast@png{.png}
\def\fast@setfile#1#2#3{%%
  \edef\fast@kind{#2}\edef\fast@file{%s/png/#3.pdf}%%
  \ifx\fast@kind\fast@png
    \ifnum0\pdffilesize{\fast@file}>0
      \edef\Gin@base{%s/png/#3}\def\Gin@ext{.pdf}%%
      \fast@graphic{pdf}{.pdf}{\Gin@base\Gin@ext}%%
    \else \fast@graphic{#1}{#2}{#3}\fi
  \else \fast@graphic{#1}{#2}{#3}\fi}
\AddToHook{begindocument/before}{%%
  \pdfmapfile{%s}%%
  \ifdefined\Gin@setfile \let\fast@graphic\Gin@setfile \let\Gin@setfile\fast@setfile \fi}
\catcode`\@=12
\input mylatexformat.ltx
]]):format(self.dir, self.dir, self.map))
  return self
end

function M.able(tex, engine)
  local text = read(tex)
  return engine == "-pdf" and body(text) and not vim.fs.basename(tex):find("[~#%%]")
    and not text:find("fontspec") and not text:find("minted") and not text:find("shell%-escape")
    and #vim.fs.find({ "latexmkrc", ".latexmkrc" }, { path = vim.fs.dirname(tex) }) == 0
end

function M:run(command, done, extra)
  return vim.system(command, { cwd = self.root, env = vim.tbl_extend("force", env, extra or {}), stdin = "" }, vim.schedule_wrap(done))
end

function M:stamps(paths)
  local all = {}
  for i, path in ipairs(paths) do all[i] = stamp(path) end
  return table.concat(all)
end

function M:local_files(fls)
  local found, seen = {}, { [self.tex] = true }
  for path in read(fls):gmatch("INPUT ([^\n]+)") do
    path = vim.fs.normalize(path:sub(1, 1) == "/" and path or self.root .. "/" .. path):gsub("/%./", "/")
    if vim.startswith(path, self.dir .. "/png/") then path = self.root .. path:sub(#self.dir + 5, -5) end
    if vim.startswith(path, self.root .. "/") and not vim.startswith(path, self.dir) and not seen[path] then
      seen[path] = true
      table.insert(found, path)
    end
  end
  return found
end

function M:preamble(text)
  return text:sub(1, body(text)) .. self:stamps(self.loaded or {})
end

-- Load the preamble and save TeX's state right after it.
function M:prepare(done)
  self:drop()
  self:all_fonts()
  local source = self.dir .. "/" .. self.name
  write(source, self.text)
  self:run({
    "pdflatex", "-ini", "-recorder", "-interaction=nonstopmode", "-file-line-error", "-output-directory=" .. self.dir, "-jobname=preamble",
    "&pdflatex", "\\input " .. self.dir .. "/fast.tex", '"' .. source .. '"',
  }, function(result)
    if result.code ~= 0 then
      if not self.loaded then return self.on.unable() end
      -- It worked before, so this is a slip in the preamble.
      self.key = nil
      self.on.shown(nil, self.dir .. "/preamble.log", source)
      return self:finish()
    end
    self.loaded = self:local_files(self.dir .. "/preamble.fls")
    self.key = self:preamble(self.text)
    done()
  end)
end

-- Start TeX on the first part of the paper; it then waits for the rest.
function M:start(prefix)
  local slot = table.remove(self.free, 1)
  if not slot then return end
  for path, text in pairs(self.store) do write(slot .. "/" .. path, text) end
  os.remove(slot .. "/main.log")
  local job = { slot = slot, prefix = prefix, piped = slot .. "/" .. self.name, stamps = self:stamps(self.inputs), finish = function() end }
  job.pipe = uv.new_pipe()
  job.pipe:open(uv.fs_open(job.piped, uv.constants.O_RDWR + uv.constants.O_NONBLOCK, 0))
  job.process = vim.system({
    "pdflatex", "-fmt=preamble", "-no-parse-first-line", "-recorder", "-interaction=nonstopmode", "-file-line-error",
    "-synctex=1", "-output-directory=" .. slot, "-jobname=main",
  }, { cwd = self.root, env = vim.tbl_extend("force", env, { TEXFORMATS = self.dir .. ":" }), stdin = '"' .. job.piped .. '"\n' }, vim.schedule_wrap(function()
    if not job.pipe:is_closing() then job.pipe:close() end
    job.over = true
    job.finish()
    table.insert(self.free, slot)
  end))
  if prefix ~= "" then job.pipe:write(prefix) end
  return job
end

function M:drop(keep)
  for i = #self.waiting, 1, -1 do
    if self.waiting[i] ~= keep then table.remove(self.waiting, i).process:kill(9) end
  end
end

-- The waiting process that has read the most of what is still unchanged.
function M:pick()
  local best
  for _, job in ipairs(self.waiting) do
    if not job.over and vim.startswith(self.text, job.prefix) and (#job.prefix <= body(self.text) or job.stamps == self:stamps(self.inputs))
      and (not best or #job.prefix > #best.prefix) then best = job end
  end
  for i, job in ipairs(self.waiting) do if job == best then table.remove(self.waiting, i) end end
  return best or self:start("")
end

-- How far a waiting process may read: up to the paragraph being edited.
function M:reach()
  local text, first = self.text, body(self.text)
  local at = self.on.spot(text) or first
  if at <= first then return text:sub(1, first) end
  local cut = first
  for blank in text:sub(1, at):gmatch("\n[ \t]*\n()") do if blank > cut then cut = blank - 1 end end
  return text:sub(1, cut)
end

function M:ready()
  local start, near = self.text:sub(1, body(self.text)), self:reach()
  local kept = { [start] = 0, [near] = 0 }
  local wanted = { [start] = 1, [near] = near == start and ahead + 1 or ahead }
  local stamps = self:stamps(self.inputs)
  for i = #self.waiting, 1, -1 do
    local job = self.waiting[i]
    if job.over or not wanted[job.prefix] or kept[job.prefix] >= wanted[job.prefix] or job.stamps ~= stamps or job.store ~= self.store then
      table.remove(self.waiting, i).process:kill(9)
    else
      kept[job.prefix] = kept[job.prefix] + 1
    end
  end
  for prefix, count in pairs(wanted) do
    for _ = kept[prefix] + 1, count do
      local job = self:start(prefix)
      if job then
        job.store = self.store
        table.insert(self.waiting, job)
      end
    end
  end
end

-- The cursor moved: read ahead to where it is now.
function M:aim()
  if not self.key or self.busy then return end
  self.text = self.on.text()
  if body(self.text) and self:preamble(self.text) == self.key then self:ready() end
end

function M:all_fonts()
  if not self.full then self.full = vim.trim(vim.system({ "kpsewhich", "-progname=pdftex", "-format=map", "pdftex.map" }, { text = true }):wait().stdout) end
  os.remove(self.map)
  uv.fs_symlink(self.full, self.map)
  self.every = true
end

function M:used_fonts(log)
  local used, lines = {}, {}
  for name in log:gmatch("([^/<>{}%s]+%.[pto][ft][bafc])[>%s]") do used[name] = true end
  for line in io.lines(self.full) do
    local name = line:match("<%[?([^%s<]+%.[pto][ft][bafc])")
    -- Common math and text fonts are kept too, so new symbols don't cost anything.
    if name and (used[name] or name:find("^cm%a+%d+%.pfb") or name:find("^ms[ab]m%d+%.pfb") or name:find("^eu%a+%d+%.pfb") or name:find("^rsfs%d+%.pfb")) then table.insert(lines, line) end
  end
  os.remove(self.map)
  write(self.map, table.concat(lines, "\n") .. "\n")
  self.every = false
end

-- What the next pass reads back: labels, contents, slide lists, references.
function M:notes(slot)
  local all = {}
  for path in vim.fs.dir(slot, { depth = 4 }) do
    if path:find("%.aux$") or path:find("^main%.[tln]o[cft]$") or path:find("^main%.out$") or path:find("^main%.nav$") or path:find("^main%.snm$") or path:find("^main%.bbl$") then all[path] = read(slot .. "/" .. path) end
  end
  return all
end

function M:bibliography(slot, notes, done)
  local bcf, key, command, files = read(slot .. "/main.bcf"), "", nil, {}
  if bcf ~= "" then
    command = { "biber", "--output-directory=" .. slot, slot .. "/main" }
    key = bcf
    for path in bcf:gmatch("<bcf:datasource[^>]*>([^<]+)<") do table.insert(files, self.root .. "/" .. path) end
  else
    for name, text in vim.spairs(notes) do
      for line in (name:find("%.aux$") and text or ""):gmatch("\\[cb]i[tb][^\n]+") do
        if line:find("^\\citation") or line:find("^\\bibdata") or line:find("^\\bibstyle") then key = key .. line end
        for path in (line:match("^\\bibdata{(.*)}") or ""):gmatch("[^,]+") do
          table.insert(files, self.root .. "/" .. path:gsub("%.bib$", "") .. ".bib")
          command = { "bibtex", slot .. "/main" }
        end
      end
    end
  end
  self.bibs = files
  key = key .. self:stamps(files)
  if not command or key == self.cited then return done(false) end
  self.cited = key
  -- BibTeX refuses the long log lines TeX is given, and hidden folders like ~/.cache.
  self:run(command, function() done(true) end, { max_print_line = "79", openout_any = "a" })
end

-- Figures are decoded once instead of on every pass.
function M:figures()
  for _, path in ipairs(self.inputs) do
    local inside = path:sub(#self.root + 2)
    if path:find("%.png$") and not inside:find("[%s~#%%{}\\]") and self.sizes[path] ~= stamp(path) then
      local folder, name = vim.fs.dirname(self.dir .. "/png/" .. inside), vim.fs.basename(path)
      self.sizes[path] = stamp(path)
      fn.mkdir(folder, "p")
      os.remove(folder .. "/" .. name .. ".pdf")
      self:run({
        "pdflatex", "-interaction=nonstopmode", "-output-directory=" .. self.dir .. "/png", "-jobname=" .. fn.sha256(path):sub(1, 12),
        ("\\pdfcompresslevel1\\setbox0\\hbox{\\pdfximage{%s}\\pdfrefximage\\pdflastximage}\\pdfhorigin0pt\\pdfvorigin0pt\\pdfpagewidth\\wd0\\pdfpageheight\\ht0\\shipout\\box0\\csname @@end\\endcsname"):format(inside),
      }, function(result)
        if result.code == 0 then uv.fs_rename(self.dir .. "/png/" .. fn.sha256(path):sub(1, 12) .. ".pdf", folder .. "/" .. name .. ".pdf") end
      end)
    end
  end
end

function M:pass(count)
  local before = self.store
  local job = count == 1 and self:pick() or self:start("")
  self.running = job
  if not job then return vim.defer_fn(function() self:pass(count) end, 10) end
  job.finish = function()
    local log = read(job.slot .. "/main.log")
    if log:find("Font %S+ at %d+ not found") or log:find("mktexpk") or log:find("%.%d+pk[>%s]") then
      if self.every then return self.on.unable() end
      self:drop()
      self:all_fonts()
      return self:pass(count)
    end
    if self.every then self:used_fonts(log) self:drop() end
    local written = log:find("Output written on", 1, true)
    self.on.shown(written and job.slot, job.slot .. "/main.log", job.piped)
    if not written then return self:finish() end
    self.inputs = self:local_files(job.slot .. "/main.fls")
    self:figures()
    local after = self:notes(job.slot)
    if self.again and vim.deep_equal(before, after) then return self:finish() end
    self:bibliography(job.slot, after, function(cited)
      if cited then after = self:notes(job.slot) end
      local same = vim.deep_equal(before, after)
      if not same then
        self.store = after
        for path, text in pairs(after) do write(self.dir .. "/notes/" .. path, text) end
      end
      if same or self.again or count == 4 then return self:finish() end
      self:pass(count + 1)
    end)
  end
  if not job.pipe:is_closing() then
    job.pipe:write(self.text:sub(#job.prefix + 1))
    -- TeX stops at \\end{document}. If that is missing it needs the end of the
    -- file, which only counts once TeX has opened its side.
    local timer = uv.new_timer()
    timer:start(100, 100, function()
      local open = not job.over and not job.pipe:is_closing()
      if open and not (uv.fs_stat(job.slot .. "/main.log") and job.pipe:get_write_queue_size() == 0) then return end
      if open then job.pipe:close() end
      timer:close()
    end)
  end
  if count == 1 and self.key then self:ready() end
end

function M:stop()
  self:drop()
  if self.running and not self.running.over then self.running.process:kill(9) end
end

-- The pane's own copy, with the positions that belong to it.
function M:keep(slot)
  uv.fs_copyfile(slot .. "/main.pdf", self.dir .. "/shown.pdf")
  uv.fs_copyfile(slot .. "/main.synctex.gz", self.dir .. "/shown.synctex.gz")
  return self.dir .. "/shown.pdf"
end

function M:finish()
  self.busy = false
  self.watched = self:watch()
  if self.again then return self:build() end
  if self.key then self:ready() end
end

function M:build(anyway)
  if self.busy then self.again = true return end
  local text = self.on.text()
  if not body(text) or not anyway and text == self.built and self.watched == self:watch() then return end
  self.built = text
  self:figures()
  self.busy, self.again, self.text = true, false, text
  self.watched = self:watch()
  self.on.started()
  if self.key and self.key == self:preamble(text) then return self:pass(1) end
  self:prepare(function() self:pass(1) end)
end

function M:watch() return self:stamps(self.inputs) .. self:stamps(self.bibs or {}) .. self:stamps(self.loaded or {}) end

-- A figure or bibliography changed on disk.
function M:poll()
  if self.busy or not self.key or self.watched == self:watch() then return end
  self:build()
end

return M
