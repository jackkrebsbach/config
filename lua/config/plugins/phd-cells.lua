-- Run fenced code in vault notes with Molten. It loads on the first run.
local api = vim.api
-- Set before lazy.nvim installs the plugin, which needs it to register Molten.
vim.g.python3_host_prog = vim.fn.stdpath("data") .. "/phd-cells/bin/python"
local kernels = { python = "python3", py = "python3", r = "ir", julia = "julia-1.12", jl = "julia-1.12" }

local function warn(message) vim.notify(message, vim.log.levels.WARN, { title = "Cells" }) end

local function cells()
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
  return found
end

local take_over
-- Each note has its own kernels. `kernel: name` in the properties replaces
-- the Python one.
local function kernel(lang)
  local name = kernels[lang]
  if name == "python3" then
    local lines = api.nvim_buf_get_lines(0, 0, 64, false)
    for i = 2, lines[1] == "---" and #lines or 0 do
      if lines[i] == "---" then break end
      name = lines[i]:match("^kernel:%s*[\"']?([^\"']-)[\"']?%s*$") or name
    end
  end
  local function running()
    for _, id in ipairs(vim.fn.MoltenRunningKernels(true)) do
      if id == name or id:gsub("_%d+$", "") == name then return id end
    end
  end
  local id = running()
  if id then return id end
  vim.cmd("MoltenInit " .. name)
  take_over()
  return running()
end

-- Output from code sent before a kernel is ready is lost, so hold the cells.
-- Marks keep their place if the note is edited meanwhile.
local waiting, marks = {}, api.nvim_create_namespace("phd.cells")
local ready = {}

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

local function unfinished(buf, row)
  return vim.tbl_filter(function(run) return run.buf == buf and not run.output and (not row or fence_row(run) == row) end, runs)
end

local function draw(buf)
  local rows = {}
  for _, run in ipairs(runs) do
    local row = run.buf == buf and fence_row(run)
    if row then
      rows[row] = rows[row] or {}
      for _, line in ipairs(run.text) do
        if #run.plots == 0 or line[1][1]:find("%S") then table.insert(rows[row], line) end
      end
      for _, plot in ipairs(run.plots) do vim.list_extend(rows[row], plot.cells or {}) end
    end
  end
  api.nvim_buf_clear_namespace(buf, blocks, 0, -1)
  for row, lines in pairs(rows) do
    if #lines > 0 then api.nvim_buf_set_extmark(buf, blocks, row, 0, { virt_lines = lines }) end
  end
end

local function forget(gone)
  local changed = {}
  runs = vim.tbl_filter(function(run)
    if not api.nvim_buf_is_valid(run.buf) then return false end
    local code, row = api.nvim_buf_get_extmark_by_id(run.buf, marks, run.code, {})[1], fence_row(run)
    if code and row and not (gone and gone(run, code + 1)) then return true end
    api.nvim_buf_del_extmark(run.buf, marks, run.code)
    -- Molten deletes the output of code that becomes empty.
    if run.line and row then
      api.nvim_buf_set_extmark(run.buf, api.nvim_get_namespaces()["molten-extmarks"], row, 0, { id = run.last })
    end
    changed[run.buf] = true
    return false
  end, runs)
  for buf in pairs(changed) do draw(buf) end
end

local function tick(run, sign)
  local row = api.nvim_buf_get_extmark_by_id(run.buf, marks, run.code, {})[1]
  api.nvim_buf_set_extmark(run.buf, marks, row, 0, {
    id = run.code, virt_text = { { " " .. sign, "MoltenVirtualText" } }, hl_mode = "combine",
  })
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
  for _, run in ipairs(runs) do if run.output then shown[run.output] = true end end
  local found, ns = output_marks(buf)
  for _, mark in ipairs(found) do
    local lines = mark[4].virt_lines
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
        if not run.line then table.insert(run.text, 1, output.header) end
        api.nvim_buf_set_extmark(buf, ns, row, 0, { id = output.id })
        if run.line and output.sign then tick(run, output.sign) end
      end
    end
  end
  if changed then draw(buf) end
end

-- Molten redraws on its own timer. Run it from here instead, so its text never
-- reaches the screen before it is collected.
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
    group = group, callback = function() collect(api.nvim_get_current_buf()) end,
  })
  api.nvim_create_autocmd("ExitPre", { group = group, callback = function() vim.fn.timer_stop(timer) end })
end

local function evaluate(id, code)
  local buf, fence, seen = api.nvim_get_current_buf(), code.fence - 1, {}
  -- Running code again replaces what it printed before.
  forget(function(run, row) return run.buf == buf and row >= code.first and row <= code.last end)
  for _, mark in ipairs((output_marks(buf))) do seen[mark[1]] = true end
  vim.fn.MoltenEvaluateRange(id, code.first, code.last)
  local span, found, ns = {}, output_marks(buf)
  for _, mark in ipairs(found) do
    local lines = mark[4].virt_lines
    if not seen[mark[1]] and not lines then
      table.insert(span, mark[1])
    elseif not seen[mark[1]] and mark[2] == code.last - 1 then
      api.nvim_buf_set_extmark(buf, ns, fence, 0, { id = mark[1], virt_lines = lines })
    end
  end
  if #span < 2 then return end
  -- Molten drops the whole cell's output once one of its lines runs.
  forget(function(run) return run.buf == buf and not run.line and fence_row(run) == fence end)
  if code.line then api.nvim_buf_set_extmark(buf, ns, fence, 0, { id = span[1], right_gravity = false }) end
  api.nvim_buf_set_extmark(buf, ns, fence, 1, { id = span[2] })
  local mark = api.nvim_buf_set_extmark(buf, marks, code.last - 1, 0, {})
  local run = { buf = buf, last = span[2], code = mark, line = code.line, text = {}, plots = {} }
  table.insert(runs, run)
  if run.line then tick(run, "…") end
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

local function submit(id, code)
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

-- Keep plots to a readable size. Snacks also puts a blank in front of the line
-- an image hangs from, which would shift the last line of code.
local function tidy_plots()
  local plots, shown, owners = require("load_snacks_nvim").snacks_api, {}, {}
  local from_file, render = plots.from_file, plots.render
  plots.from_file = function(path, opts)
    local id = from_file(path, opts)
    opts.opts.max_height = 18
    shown[id] = opts
    local run = not owners[id] and unfinished(opts.buffer, opts.y - 1)[1]
    if run then
      owners[id] = { run = run, plot = {} }
      table.insert(run.plots, owners[id].plot)
    end
    return id
  end
  plots.render = function(id)
    render(id)
    local plot, owner = shown[id].placement, owners[id]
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
end

-- Completion and hover inside a cell. Otter passes each language's code to its
-- own server. It has to start again when a note gains a language.
local servers = { r = true, python = true }
local function complete(buf)
  local row, lang = vim.fn.line("."), nil
  for _, cell in ipairs(cells()) do
    if row >= cell.first and row <= cell.last and table.concat(api.nvim_buf_get_lines(buf, cell.first, cell.last - 1, false)):find("%S") then
      lang = ({ py = "python" })[cell.lang] or cell.lang
    end
  end
  if not servers[lang] then return end
  local otter = require("otter")
  local raft = require("otter.keeper").rafts[buf]
  if not raft or not raft.buffers[lang] then return otter.activate(vim.tbl_keys(servers), true, false) end
  -- Reloading the note detaches it.
  local id = raft.otterls.client_id
  if id and not vim.lsp.buf_is_attached(buf, id) then vim.lsp.buf_attach_client(buf, id) end
end

-- Suggest what VS Code would: names that start like the typed word, without
-- R's internal methods or deprecated names, and with whole packages last.
local methods = {}
local function find_methods()
  local code = [[for (p in c("base", "stats", "utils", "graphics")) for (n in grep(".", getNamespaceExports(p), fixed = TRUE, value = TRUE))
    if (isS3method(n, envir = asNamespace(p))) cat(n, "\n", sep = "")]]
  vim.system({ "Rscript", "--vanilla", "-e", code }, { text = true }, function(result)
    for name in result.stdout:gmatch("[^\n]+") do methods[name] = true end
  end)
end
local function tidy(ctx, items)
  if vim.bo[ctx.bufnr].filetype ~= "markdown" then return items end
  local line, lang = ctx.line:sub(1, ctx.cursor[2]), nil
  for _, cell in ipairs(cells()) do
    if ctx.cursor[1] > cell.first and ctx.cursor[1] < cell.last then lang = cell.lang end
  end
  if not lang or lang == "py" or lang == "python" then return items end
  local r = lang == "r"
  local start = line:match(r and "([%w._]*)$" or "([%w_]*)$"):sub(1, 1):lower()
  local loading = r and (line:find("library%([%w._]*$") or line:find("require%([%w._]*$"))
  return vim.tbl_filter(function(item)
    if item.source_id ~= "lsp" then return true end
    local package = item.kind == vim.lsp.protocol.CompletionItemKind.Module
    if loading and not package then return false end
    if r and package and not loading then item.score_offset = -20 end
    return item.label:sub(1, #start):lower() == start and not (r and (methods[item.label] or item.label:find("%w_$")))
  end, items)
end

-- Only for the code Otter takes out of notes, not for other R or Python files.
local function setup_servers()
  require("otter").setup({ lsp = { diagnostic_update_events = { "InsertLeave", "TextChanged", "BufWritePost" } } })
  local function root(buf, on_dir)
    local name = api.nvim_buf_get_name(buf)
    if name:find(".otter.", 1, true) then on_dir(vim.fs.dirname(name)) end
  end
  vim.lsp.config("phd_r", {
    cmd = { "R", "--no-echo", "-e", "languageserver::run()" }, filetypes = { "r" }, root_dir = root,
  })
  vim.lsp.config("phd_python", {
    cmd = require("studio.pyrefly").cmd,
    filetypes = { "python" }, root_dir = root,
    settings = require("studio.pyrefly").settings(vim.g.python3_host_prog),
    before_init = function(params, config) params.initializationOptions = config.settings.python end,
  })
  vim.lsp.enable({ "phd_r", "phd_python" })
  find_methods()
  local sources = require("blink.cmp.config").sources
  local transform = sources.transform_items
  sources.transform_items = function(ctx, items) return tidy(ctx, transform(ctx, items)) end
end

local function attach(buf)
  local function map(lhs, action, desc) vim.keymap.set("n", lhs, action, { buffer = buf, desc = desc }) end
  map("<leader>rr", function() run("here") end, "Run cell")
  map("<leader>rl", run_line, "Run line and move to the next")
  vim.keymap.set({ "n", "i" }, "<D-CR>", run_line, { buffer = buf, desc = "Run line and move to the next" })
  vim.keymap.set({ "n", "i" }, "<D-S-CR>", function() run("here") end, { buffer = buf, desc = "Run cell" })
  map("<leader>ra", function() run("all") end, "Run all cells")
  map("<leader>ru", function() run("above") end, "Run cells up to here")
  map("<leader>ri", function() each_kernel("MoltenInterrupt") end, "Interrupt cells")
  map("<leader>rx", function() each_kernel("MoltenRestart!", true) end, "Restart kernels and clear output")
  map("<leader>ro", function()
    if not package.loaded["output_window"] then return warn("Nothing has run in this note yet.") end
    -- The output of single lines belongs to the closing fence.
    local row = vim.fn.line(".")
    for _, cell in ipairs(cells()) do
      for _, run in ipairs(row >= cell.first and row <= cell.last and runs or {}) do
        local at = api.nvim_buf_get_extmark_by_id(run.buf, marks, run.code, {})[1]
        if run.line and run.buf == buf and at and at + 1 > cell.first and at + 1 < cell.last then
          api.nvim_win_set_cursor(0, { cell.last, 0 })
          vim.fn.MoltenOnCursorMoved()
        end
      end
    end
    vim.cmd("noautocmd MoltenEnterOutput")
    vim.cmd("noautocmd MoltenEnterOutput")
  end, "Open cell output")
  api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI" }, {
    group = api.nvim_create_augroup("PhdCells" .. buf, {}), buffer = buf, callback = function() complete(buf) end,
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
    vim.g.molten_auto_open_output = false
    vim.g.molten_virt_text_output = true
    vim.g.molten_virt_text_max_lines = 20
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
  config = tidy_plots,
} }
