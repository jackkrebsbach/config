local Source = {}
Source.__index = Source

function Source.new(opts)
  return setmetatable({ request = opts.request }, Source)
end

function Source:get_trigger_characters()
  return { "@" }
end

function Source:get_completions(ctx, done)
  local row, col = unpack(ctx.cursor)
  local prefix = ctx.line:sub(1, col)
  local at, query = prefix:match("()@([%w._%-]*)$")
  if not at or #query < 2 or (at > 1 and prefix:sub(at - 1, at - 1):match("[%w._]")) then
    return done()
  end
  return self.request("search", query, function(rows)
    local items = {}
    for _, ref in ipairs(rows or {}) do
      local key, title, authors, year = unpack(ref)
      items[#items + 1] = {
        label = key,
        filterText = key .. " " .. authors .. " " .. title,
        labelDetails = { description = title },
        documentation = ("%s (%s)\n%s"):format(authors, year, title),
        kind = vim.lsp.protocol.CompletionItemKind.Reference,
        textEdit = {
          newText = key,
          range = { start = { line = row - 1, character = at }, ["end"] = { line = row - 1, character = col } },
        },
      }
    end
    done({ items = items, is_incomplete_forward = true, is_incomplete_backward = true })
  end)
end

return Source
