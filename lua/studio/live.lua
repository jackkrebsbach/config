-- Suggestions from the objects in the running kernel, as Positron adds.
local M = {}
M.__index = M
local session, match = require("studio.session"), require("studio.match")
local asks, count = {}, 0
function M.new() return setmetatable({}, M) end
function M:enabled() return match.lang(vim.api.nvim_get_current_buf()) ~= nil end
function M:get_trigger_characters()
  if match.python(vim.api.nvim_get_current_buf()) then return { ".", "'", '"' } end
  return M.here() and { "$", "@", "'", '"' } or {}
end

-- The R object whose names come next, as in x$al, x@al, x[["al or x[, "al.
function M.columns(line)
  local object, quote, typed = line:match("([%w._:$@]*[%w._])%[%[?[^%[%]()'\"]*(['\"])([^'\"]*)$")
  if object then return object .. "$", typed, quote end
  return line:match("([%w._:$@]*[%w._][$@])([%w._]*)$")
end

function M.here()
  local line = vim.api.nvim_get_current_line():sub(1, vim.api.nvim_win_get_cursor(0)[2])
  return line:find("[$@%[]") and match.lang(vim.api.nvim_get_current_buf()) == "r" and M.columns(line) ~= nil
end

function M.answer(id, items)
  asks[id](items)
  asks[id] = nil
end

-- A note's own kernel belongs to Molten. `M.note` names it when it is free.
local function ask(buf, query, done)
  local s = session.all["notebook " .. buf]
  if not s and vim.bo[buf].filetype == "markdown" then
    local kernel = M.note and M.note(query.lang)
    if not kernel then return done({}) end
    count = count + 1
    asks[count] = done
    return vim.fn.NoteNames(kernel, count, query)
  end
  s = s or session.all[query.lang]
  if not s or not s.job or s.status ~= "idle" then return done({}) end
  if query.lang == "r" then
    session.ask(s, { op = "complete", code = query.before, pos = #query.before }, function(reply) done(reply.items) end)
  else
    session.ask(s, { op = "suggest", before = query.before, after = query.after }, function(reply) done(reply.items) end)
  end
end

local function r_items(ctx, base, typed, quote, found)
  local items, row = {}, ctx.cursor[1] - 1
  local from, to = vim.str_utfindex(ctx.line, "utf-16", ctx.cursor[2] - #typed), vim.str_utfindex(ctx.line, "utf-16", ctx.cursor[2])
  for i, name in ipairs(found) do
    name = name:sub(#base + 1)
    local label = name:match("^`(.*)`$") or name
    if name ~= "" then
      table.insert(items, {
        label = label, filterText = label, kind = vim.lsp.protocol.CompletionItemKind.Field, sortText = ("%04d"):format(i),
        textEdit = { newText = quote and label or name, range = { start = { line = row, character = from }, ["end"] = { line = row, character = to } } },
      })
    end
  end
  return items
end

function M:get_completions(ctx, callback)
  local col, lang = ctx.cursor[2], match.lang(ctx.bufnr)
  local line = ctx.line:sub(1, col)
  local base, typed, quote = line, nil, nil
  if lang == "r" then base, typed, quote = M.columns(line) end
  if not base then return callback({ items = {} }) end
  ask(ctx.bufnr, { lang = lang, before = base, after = ctx.line:sub(col + 1) }, function(found)
    if lang == "r" then found = r_items(ctx, base, typed, quote, found)
    else for _, item in ipairs(found) do item.insertTextFormat = item.snippet and 2 or 1 end end
    callback({ items = found, is_incomplete_forward = false, is_incomplete_backward = true })
  end)
end
return M
