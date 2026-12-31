local M = {}

-- Invisible (background-colored) strut: gives every equation at least one full
-- line of height so short ones aren't scaled up. Larger height = smaller math.
local strut = [[{\color[HTML]{161616}\rule[-5pt]{0.4pt}{17pt}}]]

-- Environments that can't be nested inside \[ \]
local toplevel = { align = true, equation = true, gather = true, multline = true, eqnarray = true, alignat = true, flalign = true }

-- Scrolling drags the cursor through equations. Keep those rendered until a key
-- or a click puts the cursor somewhere on purpose.
local before_scroll
vim.on_key(function(_, typed)
  local key = typed and typed ~= "" and vim.fn.keytrans(typed) or "<MouseMove>"
  if key:find("ScrollWheel") or key == "<C-E>" or key == "<C-Y>" then
    before_scroll = before_scroll or vim.api.nvim_win_get_cursor(0)
  elseif key ~= "<MouseMove>" then
    before_scroll = nil
  end
end, vim.api.nvim_create_namespace("snacks_math.scroll"))

local function cursor_inside(img)
  if img.buf ~= vim.api.nvim_get_current_buf() then return false end
  local r = img.opts.range
  if not r then return false end
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  if vim.fn.mode():find("^[vV\22]") then
    local other = vim.fn.line("v")
    return math.min(row, other) <= r[3] and math.max(row, other) >= r[1]
  end
  if before_scroll and not vim.deep_equal(before_scroll, { row, col }) then return false end
  if r[1] ~= r[3] then return row >= r[1] and row <= r[3] end

  local from, to, line = r[2], r[4], r[1]
  if img.eids[1] then
    local ns = Snacks.image.placement.ns
    local m = vim.api.nvim_buf_get_extmark_by_id(img.buf, ns, img.eids[1], { details = true })
    if m[3] and m[3].end_col then line, from, to = m[1] + 1, m[2], m[3].end_col end
  end
  return row == line and col >= from and col < to
end

function M.setup()
  local doc = require("snacks.image.doc")
  local inline = require("snacks.image.inline")
  local placement = require("snacks.image.placement")

  local latex = doc.transforms.latex
  doc.transforms.latex = function(img, ctx)
    if img.content and img.ext == "math.tex" then
      local c = vim.trim(img.content):gsub("^%$+`?", ""):gsub("`?%$+$", "")
      c = vim.trim(c:gsub("^\\[%[%(]", ""):gsub("\\[%]%)]$", ""))
      if not toplevel[c:match("^\\begin{(%a+)%*?}")] then img.content = strut .. c end
    end
    return latex(img, ctx)
  end

  local update = placement.update
  placement.update = function(self)
    if self.opts and self.opts.inline and self.opts.conceal then self.hidden = cursor_inside(self) end
    return update(self)
  end

  -- Only the equation under the cursor shows its source
  inline.conceal = function(self)
    local row, rendered, source = vim.fn.line("."), false, false
    for _, img in pairs(self.imgs) do
      if img.opts.conceal then
        local inside = cursor_inside(img)
        if inside then source = true end
        -- At once: Snacks waits a moment, which shows half of the source first.
        if inside ~= (img.hidden or false) and img:ready() then Snacks.image.placement.update(img) end
        local r = img.opts.range
        if not inside and r and row >= r[1] and row <= r[3] then rendered = true end
      end
    end
    local cc = (rendered or not source) and M.marks and M.marks(row) or ""
    -- Changing the option redraws the window, so wait for insert mode.
    if rendered and (cc == "" or vim.fn.mode() ~= "n") then cc = "nic" end
    if vim.wo.concealcursor ~= cc then vim.wo.concealcursor = cc end
    require("utils.sideways").source(rendered and vim.fn.mode() == "i")
    if M.moved then M.moved() end
  end

  local new = inline.new
  inline.new = function(buf)
    local self = new(buf)
    vim.api.nvim_create_autocmd({ "CursorMovedI", "TextChangedI", "TextChanged" }, {
      group = "snacks.image.inline." .. buf,
      buffer = buf,
      callback = function() self:conceal() end,
    })
    return self
  end

  -- Refresh the cursor line once new equations have been picked up
  local inline_update = inline.update
  inline.update = function(self)
    inline_update(self)
    vim.defer_fn(function()
      if vim.api.nvim_get_current_buf() == self.buf then self:conceal() end
    end, 50)
  end
end

return M
