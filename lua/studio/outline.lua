-- Headings, cells and functions, in a pane on the left.
local M = { items = {} }
local api = vim.api
local code, notebook, session = require("studio.code"), require("studio.notebook"), require("studio.session")
local ns = api.nvim_create_namespace("studio.outline")
local queries = {
  python = "(function_definition name: (identifier) @name) (class_definition name: (identifier) @name)",
  r = "(program (binary_operator lhs: (identifier) @name rhs: (function_definition)))",
}

local function open(win) return win and api.nvim_win_is_valid(win) end
local function focused() return open(M.win) and api.nvim_get_current_win() == M.win end
function M.is_open() return open(M.win) end

local function first_line(buf, cell)
  for _, line in ipairs(api.nvim_buf_get_lines(buf, cell.first - 1, cell.last, false)) do
    if line:find("%S") then return vim.trim(line) end
  end
  return "Empty cell"
end

local function definitions(buf, lang, level)
  local found, query = {}, vim.treesitter.query.parse(lang, queries[lang])
  for _, node in query:iter_captures(vim.treesitter.get_parser(buf, lang):parse()[1]:root(), buf) do
    local depth, parent, inner = level, node:parent():parent(), false
    while parent do
      if parent:type() == "class_definition" then depth = depth + 1 end
      if parent:type() == "function_definition" then inner = true end
      parent = parent:parent()
    end
    if not inner then table.insert(found, { row = node:start() + 1, level = depth, text = vim.treesitter.get_node_text(node, buf) }) end
  end
  return found
end

local function find(buf, lang)
  local items, nb = {}, notebook.open[buf]
  for _, head in ipairs(nb and nb.heads or {}) do
    table.insert(items, { row = head.row, level = head.level, heading = true, text = (head.text:gsub("%[(.-)%]%(.-%)", "%1"):gsub("[*`]", "")) })
  end
  if nb and #items > 0 then return items end
  for _, cell in ipairs(code.cells(buf, lang)) do
    if nb or cell.mark then
      table.insert(items, { row = cell.mark or cell.first, level = 1, text = cell.title and cell.title ~= "" and cell.title or first_line(buf, cell) })
    end
  end
  if not nb and queries[lang] then
    vim.list_extend(items, definitions(buf, lang, #items > 0 and 2 or 1))
    table.sort(items, function(a, b) return a.row < b.row end)
  end
  return items
end

local function mark()
  local row, current = api.nvim_win_get_cursor(M.code)[1], nil
  for i, item in ipairs(M.items) do if item.row <= row then current = i end end
  api.nvim_buf_clear_namespace(M.buf, ns, 0, -1)
  for i, item in ipairs(M.items) do
    if item.heading and item.level == 2 then api.nvim_buf_set_extmark(M.buf, ns, i - 1, 0, { end_row = i, hl_group = "StudioMagenta", strict = false }) end
  end
  if current then
    local item = M.items[current]
    api.nvim_buf_set_extmark(M.buf, ns, current - 1, 0, { line_hl_group = item.heading and item.level == 2 and "StudioAccent" or "StudioTab", virt_text = { { "▎", "StudioAccent" } }, virt_text_pos = "overlay" })
  end
  if not focused() then api.nvim_win_set_cursor(M.win, { current or 1, 0 }) end
end

local function draw()
  local buf = api.nvim_win_get_buf(M.code)
  local tick = buf .. " " .. api.nvim_buf_get_changedtick(buf)
  if M.tick ~= tick then
    M.tick, M.items = tick, find(buf, M.lang(buf))
    local top, lines = 6, {}
    for _, item in ipairs(M.items) do top = math.min(top, item.level) end
    for i, item in ipairs(M.items) do lines[i] = "  " .. ("  "):rep(item.level - top) .. item.text end
    vim.bo[M.buf].modifiable = true
    api.nvim_buf_set_lines(M.buf, 0, -1, false, #lines > 0 and lines or { "  Nothing to list yet" })
    vim.bo[M.buf].modifiable = false
  end
  mark()
end

local function look()
  session.look(M.win, "%#StudioTab#  Outline")
  local options = { wrap = false, winfixwidth = true, scrolloff = 2, cursorline = focused(), fillchars = "eob: ", list = true, listchars = "extends:…",
    winhighlight = "WinBar:StudioBar,WinBarNC:StudioBar,Normal:StudioMuted,NormalNC:StudioMuted,CursorLine:PmenuSel" }
  for name, value in pairs(options) do vim.wo[M.win][0][name] = value end
end

local function leave(restore)
  local from = M.from
  M.from = nil
  if restore and from then api.nvim_win_call(M.code, function() vim.fn.winrestview(from) end) end
  api.nvim_set_current_win(M.code)
end

local function choose(row)
  local item = M.items[row or vim.fn.line(".")]
  if not item then return end
  leave(true)
  vim.cmd("normal! m'")
  api.nvim_win_set_cursor(0, { item.row, 0 })
  vim.cmd("normal! zt")
end

function M.close()
  if open(M.win) then api.nvim_win_close(M.win, true) end
  M.win = nil
end

local function hide()
  M.on = false
  leave(true)
  M.close()
  session.fit()
end

local function create()
  M.buf = api.nvim_create_buf(false, true)
  api.nvim_buf_set_name(M.buf, "studio://outline")
  vim.bo[M.buf].bufhidden, vim.bo[M.buf].modifiable = "hide", false
  vim.b[M.buf].studio_pane = "outline"
  local function map(keys, action, desc)
    for key in keys:gmatch("%S+") do vim.keymap.set("n", key, action, { buffer = M.buf, desc = desc, nowait = true }) end
  end
  map("<CR>", function() choose() end, "Go there")
  map("q <Esc>", function() leave(true) end, "Back to the code")
  map("<leader>of", hide, "Hide outline")
  map("<LeftRelease>", function()
    local mouse = vim.fn.getmousepos()
    if mouse.winid == M.win and mouse.winrow > 1 and mouse.winrow - 1 <= vim.fn.line("$") - vim.fn.line("w0") + 1 then choose(mouse.line) end
  end, "Go there")
  for key in ("rs rc rv rp rP ol ow"):gmatch("%S+") do
    map("<leader>" .. key, function()
      leave(true)
      api.nvim_feedkeys(vim.keycode("<leader>" .. key), "m", false)
    end)
  end
  map("<C-\\>", function() leave(true) api.nvim_feedkeys(vim.keycode("<C-\\>"), "m", false) end)
  local function on(event, callback) api.nvim_create_autocmd(event, { buffer = M.buf, callback = callback }) end
  on("WinEnter", function()
    M.from, M.row = api.nvim_win_call(M.code, vim.fn.winsaveview), vim.fn.line(".")
    vim.wo[M.win][0].cursorline = true
  end)
  on("WinLeave", function() vim.wo[M.win][0].cursorline = false end)
  on("QuitPre", function() M.on = false end)
  -- Show the part under the cursor. Leaving puts it back.
  on("CursorMoved", function()
    local row = vim.fn.line(".")
    if not M.from or row == M.row or not M.items[row] then return end
    M.row = row
    api.nvim_win_call(M.code, function()
      api.nvim_win_set_cursor(0, { M.items[row].row, 0 })
      vim.cmd("normal! zt")
    end)
    mark()
  end)
end

local function show()
  if not M.buf then create() end
  M.tick = nil
  M.win = api.nvim_open_win(M.buf, false, { split = "left", win = M.code, width = math.max(22, math.min(34, math.floor(vim.o.columns * 0.2))) })
  look()
  session.fit()
end

-- Follow the cursor and the file in the editor.
function M.sync()
  M.evict(api.nvim_get_current_buf())
  local win = api.nvim_get_current_win()
  if vim.b.studio_pane or vim.bo.buftype ~= "" and not vim.b.studio or api.nvim_win_get_config(win).relative ~= "" then return end
  if not M.on or not vim.b.studio then return M.close() end
  M.code = win
  if not open(M.win) then show() end
  draw()
end

function M.toggle()
  M.on = true
  M.sync()
  if open(M.win) then api.nvim_set_current_win(M.win) end
end

-- A file opened from this pane belongs in the editor.
function M.evict(buf)
  if not focused() or buf == M.buf or api.nvim_win_get_buf(M.win) ~= buf then return end
  local cursor = api.nvim_win_get_cursor(M.win)
  api.nvim_win_set_buf(M.win, M.buf)
  look()
  leave()
  api.nvim_win_set_buf(M.code, buf)
  api.nvim_win_set_cursor(M.code, cursor)
end

return M
