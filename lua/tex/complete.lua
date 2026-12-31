-- What fits inside \ref{ } and \begin{ }. Labels are read from the source, so a new equation is there at once.
local api, fn = vim.api, vim.fn
local M = {}

-- What the braces before the cursor are for, and what is in them so far.
function M.inside()
  local line = api.nvim_get_current_line():sub(1, api.nvim_win_get_cursor(0)[2]):gsub("(\\%a+%*?)%b[]", "%1"):gsub("(\\%a*refrange%*?){[^{}]*}", "%1")
  local name, typed = line:match("\\(%a+)%*?{([^{}]*)$")
  if not name then return end
  if name:find("[rR]ef$") and name ~= "href" or name:find("refrange$") then return "ref", typed, name end
  if name == "begin" then return "begin", typed end
  for _, kind in ipairs({ "cite", "bib", "graphics", "input", "include", "import", "subfile", "end", "ackage", "class" }) do
    if name:find(kind) then return "vimtex", typed end
  end
end

local symbols = { cdot = "·", int = "∫", sum = "∑", partial = "∂", nabla = "∇", infty = "∞", star = "*", top = "ᵀ", leq = "≤", geq = "≥", approx = "≈", to = "→", times = "×", mid = "|" }
for name in ("mathbf boldsymbol mathrm mathcal mathbb mathit operatorname text textbf textit emph left right quad qquad hat widehat bar tilde dot ddot frac tfrac dfrac big Big bigg Bigg displaystyle nonumber underbrace"):gmatch("%a+") do symbols[name] = "" end
for name, letter in pairs({
  alpha = "α", beta = "β", gamma = "γ", delta = "δ", epsilon = "ε", varepsilon = "ε", zeta = "ζ", eta = "η", theta = "θ", kappa = "κ", lambda = "λ", mu = "μ", nu = "ν", xi = "ξ", pi = "π", rho = "ρ",
  sigma = "σ", tau = "τ", phi = "φ", varphi = "φ", chi = "χ", psi = "ψ", omega = "ω", Gamma = "Γ", Delta = "Δ", Theta = "Θ", Lambda = "Λ", Pi = "Π", Sigma = "Σ", Phi = "Φ", Psi = "Ψ", Omega = "Ω",
}) do symbols[name] = letter end
local function plain(text)
  text = text:gsub("\\label%s*{[^}]*}", ""):gsub("\\begin%s*{[^}]*}", ""):gsub("\\[,;:!]", ""):gsub("\\(%a+)", symbols)
  return vim.trim((text:gsub("[{}$&\\]", ""):gsub("%s+", " ")))
end

local function lines_of(path)
  local buf = fn.bufnr("^" .. fn.escape(path, "[]*?{}\\") .. "$")
  if buf > 0 and api.nvim_buf_is_loaded(buf) then return api.nvim_buf_get_lines(buf, 0, -1, false) end
  return vim.uv.fs_stat(path) and fn.readfile(path) or {}
end

local holds = { document = true, center = true, minipage = true, split = true, aligned = true, tabular = true, array = true, cases = true, subequations = true }
local equations = { equation = true, align = true, gather = true, multline = true, flalign = true, alignat = true, eqnarray = true }

-- Every label in the paper: its name, file, row, what it is on, and a few words of that.
local function labels(path, root, all)
  if all[path] then return all end
  all[path] = true
  local open, section, waiting = {}, nil, {}
  for row, line in ipairs(lines_of(path)) do
    line = line:gsub("\\%%", "\1"):gsub("%%.*", "")
    for file in line:gmatch("\\in[pc][ul][tu]d?e?%s*{([^}]+)}") do labels(vim.fs.normalize(root .. "/" .. file:gsub("%.tex$", "") .. ".tex"), root, all) end
    section = line:match("\\%a*section%*?%s*(%b{})") or line:match("\\chapter%*?%s*(%b{})") or section
    for name in line:gmatch("\\begin%s*{([%a*]+)}") do if not holds[name] then table.insert(open, { name = name:gsub("%*", "") }) end end
    local env = open[#open]
    if env then env.caption = env.caption or line:match("\\caption%s*(%b{})") or line:match("\\caption%s*{(.*)") end
    local text = plain(line)
    for _, label in ipairs(text ~= "" and waiting or {}) do label.text = text end
    if text ~= "" then waiting = {} end
    for name in line:gmatch("\\label%s*{([^}]+)}") do
      local label = { name = name, path = path, row = row, env = env, section = section, text = text }
      table.insert(all, label)
      if text == "" then table.insert(waiting, label) end
    end
    for name in line:gmatch("\\end%s*{([%a*]+)}") do if not holds[name] then table.remove(open) waiting = {} end end
  end
  return all
end

-- The numbers of the last PDF.
local function numbers(tex)
  local found = {}
  for _, path in ipairs({ fn.fnamemodify(tex, ":r") .. ".aux", unpack(fn.glob(require("tex.build").place(tex) .. "/notes/**/*.aux", true, true)) }) do
    for name, number in table.concat(vim.uv.fs_stat(path) and fn.readfile(path) or {}, "\n"):gmatch("\\newlabel{([^}]+)}{{([^{}]*)}") do found[name] = number end
  end
  return found
end

local function references(context, typed, command)
  local tex, here, row = fn.eval("b:vimtex.tex"), api.nvim_buf_get_name(0), context.cursor[1]
  local key, number, taken, found = typed:match("[^,]*$"):gsub("^%s+", ""):lower(), numbers(tex), {}, {}
  for name in typed:gmatch("([^,]*),") do taken[vim.trim(name)] = true end
  for _, label in ipairs(labels(tex, vim.fs.dirname(tex), {})) do
    local name = label.name:lower()
    local at = name:find(key, 1, true)
    local rank = at == 1 and 0 or at and 1 or #fn.matchfuzzy({ name }, key) > 0 and 2
    if rank and not taken[label.name] then
      local kind = label.env and label.env.name or "section"
      if command == "eqref" and not equations[kind] then rank = rank + 3 end
      label.rank = rank * 1e6 + (label.path == here and math.abs(label.row - row) or 1e5)
      local text = kind == "section" and plain(label.section or "") or label.env and label.env.caption and plain(label.env.caption) or label.text
      local at = number[label.name]
      label.about = (equations[kind] and (at and "(" .. at .. ")" or "new") or kind:gsub("^%l", string.upper) .. " " .. (at or "(new)")) .. "  " .. text
      table.insert(found, label)
    end
  end
  table.sort(found, function(a, b) return a.rank < b.rank end)

  -- \ref takes one label only, and no command here takes a space after a comma.
  local col, more = context.cursor[2], {}
  local first = context.line:sub(1, col):find("\\%a+%*?{[^{}]*$")
  if typed:find(",") and (command == "ref" or command == "eqref") and first and vim.tbl_contains(fn.eval("keys(b:vimtex.packages)"), "cleveref") then
    more = { { newText = "\\cref", range = { start = { line = row - 1, character = first - 1 }, ["end"] = { line = row - 1, character = first + #command } } } }
  end
  local range = { start = { line = row - 1, character = col - #typed:match("[^,]*$") }, ["end"] = { line = row - 1, character = col + #context.line:sub(col + 1):match("^[^,}%s]*") } }
  local items = {}
  for i, label in ipairs(found) do
    items[i] = { label = label.name, kind = 18, labelDetails = { description = label.about }, score_offset = -100 * i, textEdit = { range = range, newText = label.name }, additionalTextEdits = more }
  end
  return items
end

local blocks = {
  equation = "\n    \\label{eq:$1}\n    $0",
  figure = "[htbp]\n    \\centering\n    \\includegraphics[width=0.75\\linewidth]{$1}\n    \\caption{$2}\n    \\label{fig:$3}$0",
  table = "[htbp]\n    \\centering\n    \\begin{tabular}{${1:lll}}\n        $0\n    \\end{tabular}\n    \\caption{$2}\n    \\label{tab:$3}",
  itemize = "\n    \\item $0", enumerate = "\n    \\item $0", tabular = "{${1:lll}}\n    $0",
}
local common = { "equation", "equation*", "align", "align*", "figure", "itemize", "enumerate", "table", "tabular", "theorem", "lemma", "proof", "definition" }

local function environments(context)
  local row, col = unpack(context.cursor)
  local rest = context.line:sub(col + 1):match("^[%a*]*}?")
  local opened, used = 0, {}
  for _, line in ipairs(api.nvim_buf_get_lines(0, 0, -1, false)) do
    line = line:gsub("\\%%", ""):gsub("%%.*", "")
    for name in line:gmatch("\\begin%s*{([%a*]*)") do opened, used[name] = opened + 1, (used[name] or 0) + 1 end
    for _ in line:gmatch("\\end%s*{") do opened = opened - 1 end
  end
  -- One that has its end already is only being renamed.
  local new = opened > 0 and not context.line:sub(col + #rest + 1):find("%S")
  local order, items, seen = {}, {}, {}
  for i, name in ipairs(common) do order[name] = 100 - i end
  local range = { start = { line = row - 1, character = col - #context.line:sub(1, col):match("[%a*]*$") }, ["end"] = { line = row - 1, character = col + #rest } }
  for _, item in ipairs(fn["vimtex#complete#complete"]("env", "", "\\begin{")) do
    local name = item.word
    if not seen[name] and name ~= "document" then
      seen[name] = true
      local body = (name .. "}" .. (blocks[name] or "\n    $0") .. "\n\\end{" .. name .. "}"):gsub("\\", "\\\\")
      table.insert(items, {
        label = name, kind = 22, sortText = ("%04d"):format(1000 - (order[name] or 0) - (used[name] and 200 or 0)),
        insertTextFormat = new and 2 or 1, textEdit = { range = range, newText = new and body or name .. (rest:find("}") and "}" or "") },
      })
    end
  end
  return items
end

function M.new() return setmetatable({}, { __index = M }) end
function M:get_trigger_characters() return { "{", ",", ":", "/", "." } end
function M:get_completions(context, done)
  local kind, typed, command = M.inside()
  local items = kind == "ref" and references(context, typed, command) or kind == "begin" and environments(context) or {}
  done({ is_incomplete_forward = kind == "ref", is_incomplete_backward = kind == "ref", items = items })
end

return M
