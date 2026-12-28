-- Console completion from the running kernel, which knows live objects.
local M = {}
M.__index = M
function M.new() return setmetatable({}, M) end
function M:get_trigger_characters() return { ".", "$", "@", ":" } end
function M:get_completions(ctx, callback)
  local s
  for _, each in pairs(require("studio.session").all) do if each.input == ctx.bufnr then s = each end end
  if not s or s.status ~= "idle" then return callback({ items = {} }) end
  local lines = vim.api.nvim_buf_get_lines(ctx.bufnr, 0, -1, false)
  local before = table.concat(vim.list_slice(lines, 1, ctx.cursor[1] - 1), "\n") .. (ctx.cursor[1] > 1 and "\n" or "")
  local typed = before .. ctx.line:sub(1, ctx.cursor[2])
  require("studio.session").ask(s, { op = "complete", code = table.concat(lines, "\n"), pos = vim.fn.strchars(typed) }, function(reply)
    local kinds = vim.lsp.protocol.CompletionItemKind
    local from = vim.str_utfindex(ctx.line, "utf-16", math.max(0, vim.fn.byteidx(typed, reply.start) - #before))
    local to = vim.str_utfindex(ctx.line, "utf-16", ctx.cursor[2])
    local items = {}
    for i, name in ipairs(reply.items or {}) do
      items[i] = {
        label = name, kind = ({ ["function"] = kinds.Function, module = kinds.Module, class = kinds.Class, param = kinds.Property, keyword = kinds.Keyword })[(reply.types or {})[i]] or kinds.Variable,
        textEdit = { newText = name, range = { start = { line = ctx.cursor[1] - 1, character = from }, ["end"] = { line = ctx.cursor[1] - 1, character = to } } },
      }
    end
    callback({ items = items, is_incomplete_forward = false, is_incomplete_backward = true })
  end)
end
return M
