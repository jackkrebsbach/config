-- Finds places by their words. TeX's own positions can't see inside a title or
-- an abstract, and only know the line, not the word.
local M = {}
local hidden = {}
for name in ("cite citep citet parencite textcite ref eqref cref autoref label input include includegraphics bibliography bibliographystyle begin end usepackage documentclass"):gmatch("%a+") do hidden[name] = true end

-- The letters of the source as they appear on the page, and where each one is.
function M.letters(lines)
  local text, rows, cols = {}, {}, {}
  for row, line in ipairs(lines) do
    local i = 1
    while i <= #line do
      local char = line:sub(i, i)
      if char == "%" then break end
      local name = line:match("^\\(%a+)", i)
      if name then
        i = i + #name + 1
        if hidden[name] then i = line:match("^%*?%b[]%s*%b{}()", i) or line:match("^%*?%s*%b{}()", i) or i end
      elseif char == "\\" then i = i + 2
      elseif char == "$" then i = line:match("^%$+[^$]*%$+()", i) or i + 1
      else
        if char:find("%w") then
          text[#text + 1], rows[#rows + 1], cols[#cols + 1] = char:lower(), row, i - 1
        end
        i = i + 1
      end
    end
  end
  return table.concat(text), rows, cols
end

-- Where `near` (letters from the page, clicked at `at`) is in the source.
function M.find(lines, near, at, line)
  local text, rows, cols = M.letters(lines)
  for _, size in ipairs({ 60, 40, 28, 20, 14, 10, 6 }) do
    if size <= #near then
      for from = math.max(1, at - size + 1), math.min(at, #near - size + 1), math.max(1, math.floor(size / 5)) do
        local part, best, start = near:sub(from, from + size - 1), nil, 1
        while true do
          local hit = text:find(part, start, true)
          if not hit then break end
          local place = hit + at - from
          local far = math.abs(rows[place] - line)
          if (size >= 14 or far < 15) and (not best or far < best.far) then best = { row = rows[place], col = cols[place], far = far } end
          start = hit + 1
        end
        if best then return best.row, best.col end
      end
    end
  end
end

-- The letters around the cursor, to look for on the page.
function M.around(lines, row, col)
  -- A line that only opens an argument, such as \abstract{, stands for what follows.
  if lines[row]:find("^%s*\\%a+%s*{%s*$") and lines[row + 1] then row, col = row + 1, 0 end
  local text, rows, cols = M.letters(lines)
  local at
  for i, r in ipairs(rows) do
    if r == row and (not at or cols[i] <= col) then at = i elseif r > row then break end
  end
  if not at then return end
  local from = math.max(1, at - 60)
  return { text = text:sub(from, at + 60), at = at - from }
end

return M
