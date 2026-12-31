-- Positron's own Python language server, with Positron's settings.
local M = {}
local found = vim.fn.sort(vim.fn.glob("~/.positron/extensions/meta.pyrefly-*/bin/pyrefly", true, true), "N")
M.cmd = { found[#found], "lsp" }
function M.settings(python, mode)
  return { python = {
    pythonPath = python, pyrefly = { displayTypeErrors = "default", typeCheckingMode = mode or "default" },
    analysis = { completeFunctionParens = true, autoImportCompletions = true, diagnosticMode = "openFilesOnly", importFormat = "absolute" },
  } }
end

-- Projects with settings of their own keep them.
function M.mode(dir)
  return vim.fs.root(dir, { "pyrefly.toml", "pyproject.toml", "mypy.ini", ".mypy.ini", "pyrightconfig.json" }) and "auto" or "default"
end

-- What Positron reports, plus names used before they exist. Only the full type
-- checks find those, so the rest of what they say is left out.
local kept = {}
for code in ([[
  bad-class-definition bad-instantiation bad-keyword-argument bad-raise bad-unpacking division-by-zero invalid-annotation invalid-literal
  invalid-super-call invalid-syntax missing-import not-async parse-error type-alias-too-complex unexpected-keyword unexpected-positional-argument
  unused-coroutine fallback-search-path-relative-import inactive-code unused-import unused-parameter unused-variable reveal-type
]]):gmatch("%S+") do kept[code] = true end
local names = { ["unknown-name"] = true, ["unbound-name"] = true }
local notebook = { display = true, get_ipython = true, _ = true, In = true, Out = true }

local function tidy(err, result, ctx)
  local items = result and (result.diagnostics or result.items)
  local client = vim.lsp.get_client_by_id(ctx.client_id)
  if items and client then
    local all = client.config.settings.python.pyrefly.typeCheckingMode ~= "default"
    local uri = result.uri or ctx.params.textDocument.uri
    local lines = uri:find(".otter.", 1, true) and vim.api.nvim_buf_get_lines(vim.uri_to_bufnr(uri), 0, -1, false)
    local new = vim.tbl_filter(function(item)
      -- %magic and !commands are not Python.
      if lines and (lines[item.range.start.line + 1] or ""):find("^%s*[%%!]") then return false end
      if not names[item.code] then return all or kept[item.code] end
      item.severity = vim.diagnostic.severity.WARN
      return not (lines and notebook[item.message:match("`(.-)`")])
    end, items)
    result[result.items and "items" or "diagnostics"] = new
  end
  return vim.lsp.handlers[ctx.method](err, result, ctx)
end
M.handlers = { ["textDocument/publishDiagnostics"] = tidy, ["textDocument/diagnostic"] = tidy }

-- Underline problems as Positron does. The message shows on the cursor's line,
-- but not while typing: it is about the code as it was.
local spaces = {}
vim.api.nvim_create_autocmd({ "TextChangedI", "TextChangedP" }, { group = vim.api.nvim_create_augroup("StudioProblems", {}), callback = function(ev)
  for namespace in pairs(spaces) do vim.diagnostic.handlers.virtual_text.hide(namespace, ev.buf) end
end })
function M.show(namespace)
  spaces[namespace] = true
  vim.diagnostic.config({ signs = false, underline = true, severity_sort = true, virtual_text = {
    current_line = true, prefix = "", spacing = 3, severity = { min = vim.diagnostic.severity.WARN },
    format = function(problem)
      local name = problem.message:match("^(`.-`) is uninitialized")
      if name then return name .. " is not defined yet" end
      return (vim.split(problem.message, "\n")[1]:gsub("^Could not find name (`.-`)", "%1 is not defined"):gsub("may be uninitialized", "may not be defined"))
    end,
  } }, namespace)
end
return M
