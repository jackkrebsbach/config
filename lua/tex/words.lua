-- The source as it reads on the page, so the two can be lined up. TeX's own
-- positions only know the line, and can't see inside a title.
local M = {}
local hidden, signs = {}, {}
for name in ("cite citep citet parencite textcite ref eqref cref Cref autoref label input include includegraphics bibliography bibliographystyle begin end usepackage documentclass hspace vspace color setlength setcounter"):gmatch("%a+") do hidden[name] = true end
for name, sign in ("alpha α beta β gamma γ delta δ epsilon ε varepsilon ε zeta ζ eta η theta θ vartheta θ iota ι kappa κ lambda λ mu μ nu ν xi ξ pi π varpi π rho ρ varrho ρ sigma σ varsigma σ tau τ upsilon υ phi φ varphi φ chi χ psi ψ omega ω partial ∂ nabla ∇ infty ∞"):gmatch("(%a+) (%S+)") do signs[name] = { sign } end
for name in ("log ln exp min max sup inf lim det arg dim ker sin cos tan"):gmatch("%a+") do signs[name] = vim.split(name, "") end

-- The letters in these rows, and where each one is.
function M.letters(lines, first, last)
  local text, rows, cols = {}, {}, {}
  local function add(letter, row, col) text[#text + 1], rows[#rows + 1], cols[#cols + 1] = letter, row, col end
  for row = math.max(1, first), math.min(#lines, last) do
    local line, i = lines[row], 1
    -- Titles for the PDF's properties don't show, and running heads repeat what does.
    if line:find("^%s*pdf%a+%s*=") or line:find("^%s*\\headers") or line:find("^%s*\\mark%a+") then line = "" end
    while i <= #line do
      local char = line:sub(i, i)
      if char == "%" then break end
      local name = line:match("^\\(%a+)", i)
      if name then
        for _, letter in ipairs(signs[name] or signs[name:lower()] or {}) do add(letter, row, i - 1) end
        i = i + #name + 1
        if hidden[name] then 
          i = line:match("^%*?%b[]%s*%b{}()", i) or line:match("^%*?%s*%b{}()", i) or i
          i = line:match("^%[[htbpH!]+%]()", i) or i
        end
      elseif char == "\\" then i = i + 2
      else
        if char:find("%w") then add(char:lower(), row, i - 1) end
        i = i + 1
      end
    end
  end
  return text, rows, cols
end

-- The first line of a main file or preamble that can show up on the page.
function M.first(lines)
  for row, line in ipairs(lines) do
    if line:find("^%s*\\title") or line:find("^%s*\\author") or line:find("\\begin{document}", 1, true) then return row end
  end
end

-- The letters around the cursor, to look for on the page.
function M.around(lines, row, col)
  if lines[row]:find("^%s*\\bibliography") or lines[row]:find("^%s*\\printbibliography") then
    local class = table.concat(lines, "\n", 1, math.min(#lines, 20)):match("\n?%s*\\documentclass[^{]*{([^}]*)}") or ""
    local long = class:find("book") or class:find("rep") or class:find("thes")
    return { text = long and "bibliography" or "references", at = 0 }
  end
  local text, rows, cols = M.letters(lines, row - 80, row + 80)
  local at
  for i, r in ipairs(rows) do
    if r < row then at = i
    elseif r == row then
      if not at or rows[at] < row or cols[at] < col then at = i end
    else
      if not at or rows[at] < row and not lines[row]:find("^%s*\\end") then at = i end
      break
    end
  end
  if not at then return { text = "", at = 0 } end
  -- What follows a figure in the source is often elsewhere on the page.
  local from = math.max(1, at - 80)
  local last = rows[at] < row and at or math.min(#text, at + 80)
  return { text = table.concat(text, "", from, last), at = at - from }
end

return M
