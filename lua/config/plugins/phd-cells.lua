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
  return running()
end

-- Output from code sent before a kernel is ready is lost, so hold the cells.
-- Marks keep their place if the note is edited meanwhile.
local waiting, marks = {}, api.nvim_create_namespace("phd.cells")
local ready = {}

local function evaluate(id, cell) vim.fn.MoltenEvaluateRange(id, cell.first + 1, cell.last - 1) end

local function release(id)
  ready[id] = true
  local queue = waiting[id] or {}
  waiting[id] = nil
  for _, item in ipairs(queue) do
    if api.nvim_buf_is_valid(item.buf) then
      api.nvim_buf_call(item.buf, function()
        local row = api.nvim_buf_get_extmark_by_id(item.buf, marks, item.mark, {})[1]
        api.nvim_buf_del_extmark(item.buf, marks, item.mark)
        for _, cell in ipairs(cells()) do
          if row and cell.first == row + 1 and cell.last - cell.first > 1 then evaluate(id, cell) end
        end
      end)
    end
  end
end

local function submit(id, cell)
  if ready[id] then return evaluate(id, cell) end
  if not waiting[id] then
    waiting[id] = {}
    vim.notify("Starting " .. id .. "…", vim.log.levels.INFO, { title = "Cells" })
  end
  local mark = api.nvim_buf_set_extmark(0, marks, cell.first - 1, 0, {})
  table.insert(waiting[id], { buf = api.nvim_get_current_buf(), mark = mark })
end

local function run(which)
  require("lazy").load({ plugins = { "molten-nvim" } })
  local row, ran = vim.fn.line("."), false
  for _, cell in ipairs(cells()) do
    local here = row >= cell.first and row <= cell.last
    if (which == "all" or here or which == "above" and cell.last < row) and cell.last - cell.first > 1 then
      local id = kernel(cell.lang)
      if not id then return warn("Couldn't start the " .. cell.lang .. " kernel.") end
      submit(id, cell)
      ran = true
    end
  end
  if not ran then warn("No Python, R or Julia code to run here.") end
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
end

-- Keep plots to a readable size. Snacks also puts a blank in front of the line
-- an image hangs from, which would shift the last line of code.
local function tidy_plots()
  local plots, shown = require("load_snacks_nvim").snacks_api, {}
  local from_file, render = plots.from_file, plots.render
  plots.from_file = function(path, opts)
    local id = from_file(path, opts)
    opts.opts.max_height = 18
    shown[id] = opts
    return id
  end
  plots.render = function(id)
    render(id)
    local plot = shown[id].placement
    plot._render = function(self, extmarks)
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

-- Only for the code Otter takes out of notes, not for other R or Python files.
local function setup_servers()
  require("otter").setup({})
  local function root(buf, on_dir)
    local name = api.nvim_buf_get_name(buf)
    if name:find(".otter.", 1, true) then on_dir(vim.fs.dirname(name)) end
  end
  vim.lsp.config("phd_r", {
    cmd = { "R", "--no-echo", "-e", "languageserver::run()" }, filetypes = { "r" }, root_dir = root,
  })
  vim.lsp.config("phd_python", {
    cmd = { vim.fs.dirname(vim.g.python3_host_prog) .. "/basedpyright-langserver", "--stdio" },
    filetypes = { "python" }, root_dir = root,
    settings = {
      python = { pythonPath = vim.g.python3_host_prog },
      basedpyright = { analysis = { typeCheckingMode = "off", diagnosticMode = "openFilesOnly" } },
    },
  })
  vim.lsp.enable({ "phd_r", "phd_python" })
end

local function attach(buf)
  local function map(lhs, action, desc) vim.keymap.set("n", lhs, action, { buffer = buf, desc = desc }) end
  map("<leader>rr", function() run("here") end, "Run cell")
  map("<leader>ra", function() run("all") end, "Run all cells")
  map("<leader>ru", function() run("above") end, "Run cells up to here")
  map("<leader>ri", function() each_kernel("MoltenInterrupt") end, "Interrupt cells")
  map("<leader>rx", function() each_kernel("MoltenRestart!", true) end, "Restart kernels and clear output")
  map("<leader>ro", function()
    if not package.loaded["output_window"] then return warn("Nothing has run in this note yet.") end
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
    -- Below the closing fence.
    vim.g.molten_virt_lines_off_by_1 = true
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
