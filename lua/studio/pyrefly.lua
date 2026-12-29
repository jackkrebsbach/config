-- Positron's own Python language server, with Positron's settings.
local M = {}
local found = vim.fn.sort(vim.fn.glob("~/.positron/extensions/meta.pyrefly-*/bin/pyrefly", true, true), "N")
M.cmd = { found[#found], "lsp" }
function M.settings(python)
  return { python = {
    pythonPath = python, pyrefly = { displayTypeErrors = "default", typeCheckingMode = "auto" },
    analysis = { completeFunctionParens = true, autoImportCompletions = true, diagnosticMode = "openFilesOnly", importFormat = "absolute" },
  } }
end

-- Underline problems as Positron does. The message shows on the cursor's line.
function M.show(namespace)
  vim.diagnostic.config({ signs = false, underline = true, severity_sort = true, virtual_text = {
    current_line = true, prefix = "", spacing = 3, severity = { min = vim.diagnostic.severity.WARN },
    format = function(problem) return vim.split(problem.message, "\n")[1] end,
  } }, namespace)
end
return M
