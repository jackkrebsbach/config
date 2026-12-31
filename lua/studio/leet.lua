-- Practice in the leet course: redo solved exercises, without suggestions.
local M = {}
local api = vim.api
local session = require("studio.session")
local home = vim.fs.normalize("~/Documents/phd/vault/leet")

function M.redo()
  local result = vim.system({ session.python, "-m", "practice.redo" }, { cwd = home, text = true }):wait()
  if result.code ~= 0 then return vim.notify(result.stderr, vim.log.levels.ERROR) end
  local kind, text = result.stdout:match("^(%w+)%s*(.-)%s*$")
  if kind == "none" then return vim.notify(text) end
  local file = home .. "/concepts/redo.ipynb"
  local loaded = vim.fn.bufloaded(file) == 1
  if loaded then vim.cmd.buffer(vim.fn.bufnr(file)) else vim.cmd.edit(vim.fn.fnameescape(file)) end
  if kind == "new" and loaded then vim.cmd("edit!") end
  api.nvim_win_set_cursor(0, { 1, 0 })
  local fence = vim.fn.search("^```{", "cw")
  local close = vim.fn.search("^```$", "nW")
  api.nvim_win_set_cursor(0, { math.max(fence + 1, close - 1), 0 })
  if text ~= "" then vim.defer_fn(function() vim.notify(text) end, 300) end
end

function M.setup(group)
  vim.keymap.set("n", "<leader>rd", M.redo, { desc = "Redo a solved exercise" })
  api.nvim_create_autocmd({ "BufEnter", "FileType" }, { group = group, callback = function(ev)
    local s = vim.bo[ev.buf].filetype == "studio_input" and session.current()
    local path = s and s.path .. "/" or api.nvim_buf_get_name(ev.buf)
    if vim.startswith(path, home .. "/") then vim.b[ev.buf].completion = false
    elseif s then vim.b[ev.buf].completion = nil end
  end })
end

return M
