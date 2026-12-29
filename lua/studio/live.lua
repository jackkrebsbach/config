-- Suggestions from the objects in the running kernel, as Positron adds.
local M = {}
M.__index = M
local session = require("studio.session")
function M.new() return setmetatable({}, M) end
function M:get_trigger_characters() return { ".", "'", '"' } end
function M:enabled() return require("studio.match").python(vim.api.nvim_get_current_buf()) end
function M:get_completions(ctx, callback)
  local s = session.all["notebook " .. ctx.bufnr] or session.all.python
  if not s or not s.job or s.status ~= "idle" then return callback({ items = {} }) end
  local col = ctx.cursor[2]
  session.ask(s, { op = "suggest", before = ctx.line:sub(1, col), after = ctx.line:sub(col + 1) }, function(reply)
    for _, item in ipairs(reply.items) do item.insertTextFormat = item.snippet and 2 or 1 end
    callback({ items = reply.items, is_incomplete_forward = false, is_incomplete_backward = true })
  end)
end
return M
