-- Round corners for blocks of code, each a picture one character large. 0 to 3
-- have the accent along the left edge, 4 to 7 don't: top left, top right,
-- bottom left, bottom right.
local M = { changed = {} }
local current = {}

function M.get()
  local theme, cell = require("phd_writing").theme(), Snacks.image.terminal.size()
  local w, h = cell.cell_width * 2, cell.cell_height * 2
  local key = table.concat({ "corner 2", theme.paper, theme.code, theme.accent, w, h }, "-")
  if current.key == key or not Snacks.image.terminal.env().placeholders then return current end
  current = { key = key }
  local own, name = current, vim.fn.stdpath("cache") .. "/phd-writing/" .. vim.fn.sha256(key)
  local function place()
    local left = 8
    for i = 0, 7 do
      require("studio.images").place(("%s-%d.png"):format(name, i), 1, 1, function(rows)
        if not own[i] then left = left - 1 end
        own[i] = rows[1][1]
        if left == 0 and current == own then vim.schedule(function() for _, redraw in pairs(M.changed) do redraw() end end) end
      end, nil, true)
    end
  end
  if vim.uv.fs_stat(name .. "-7.png") then
    place()
    return current
  end
  vim.fn.mkdir(vim.fs.dirname(name), "p", 448)
  local size, shape = ("%dx%d"):format(2 * w, 2 * h), ("roundrectangle 0,0 %d,%d %d,%d"):format(2 * w - 1, 2 * h - 1, w * 0.8, w * 0.8)
  local plain = { "(", "-size", size, "xc:" .. theme.paper, "-fill", theme.code, "-draw", shape, ")" }
  local args = vim.list_extend({ "magick", "(" }, plain)
  vim.list_extend(args, { "(", "-size", size, "xc:" .. theme.paper, "-fill", theme.accent, "-draw", shape, "-crop", ("%dx%d+0+0"):format(math.floor(w / 4), 2 * h), "+repage", ")", "-gravity", "West", "-composite", ")" })
  vim.list_extend(args, plain)
  vim.list_extend(args, { "-gravity", "NorthWest", "-crop", ("%dx%d"):format(w, h), "+repage", "-depth", "8", "PNG24:" .. name .. "-%d.png" })
  vim.system(args, {}, vim.schedule_wrap(place))
  return current
end

return M
