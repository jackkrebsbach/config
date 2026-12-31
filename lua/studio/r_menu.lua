-- Suggest what VS Code would in R: names that start like the typed word, without
-- internal methods or deprecated names, and packages only where one is loaded.
local M, kinds = {}, vim.lsp.protocol.CompletionItemKind
local methods
local letter = "[%w._\128-\255]"

function M.setup()
  if methods then return end
  methods = {}
  local code = [[for (p in c("base", "stats", "utils", "graphics")) for (n in grep(".", getNamespaceExports(p), fixed = TRUE, value = TRUE))
    if (isS3method(n, envir = asNamespace(p))) cat(n, "\n", sep = "")]]
  vim.system({ "Rscript", "--vanilla", "-e", code }, { text = true }, function(result)
    for name in result.stdout:gmatch("[^\n]+") do methods[name] = true end
  end)
end

local function loads(line)
  local call = line:match("([%w._]+)%([\"']?[%w._]*$")
  return call == "library" or call == "require" or call == "requireNamespace" or call == "loadNamespace"
end

-- `buffers` hold the code that the server's own words come from.
function M.items(ctx, items, buffers, workspace)
  M.setup()
  local line, rest = ctx.line:sub(1, ctx.cursor[2]), ctx.line:sub(ctx.cursor[2] + 1)
  local before, loading = line:match(letter .. "*$"), loads(line)
  local start, word, counts = before:sub(1, 1):lower(), before .. rest:match("^" .. letter .. "*"), nil
  -- The server remembers words for a while after they are gone, and the one being typed.
  local function gone(label)
    if not counts then
      counts = {}
      local pattern = start == "" and letter .. "+" or "%f" .. letter .. "[" .. start .. start:upper() .. "]" .. letter .. "*"
      for _, buf in ipairs(buffers) do
        local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
        for found in text:gmatch(pattern) do counts[found] = (counts[found] or 0) + 1 end
      end
    end
    return (counts[label] or 0) <= (label == word and 1 or 0)
  end
  return vim.tbl_filter(function(item)
    if item.source_id ~= "lsp" then return true end
    if loading ~= (item.kind == kinds.Module) then return false end
    if item.label:sub(1, #start):lower() ~= start or methods[item.label] or item.label:find("%w_$") then return false end
    local own = item.kind == kinds.Text or item.detail == "[scope]" or workspace and item.detail == "[workspace]"
    return not (own and gone(item.label))
  end, items)
end

return M
