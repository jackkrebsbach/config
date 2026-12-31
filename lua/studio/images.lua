-- Turn an image into rows of cells that can go in any virtual line.
local M = {}
local host

function M.size(file, max_width, max_height, scale)
  local px, cell = Snacks.image.util.dim(file), Snacks.image.terminal.size()
  local fit = math.min(max_width * cell.cell_width / px.width, max_height * cell.cell_height / px.height, scale or math.huge)
  return math.max(1, math.floor(px.width * fit / cell.cell_width)), math.max(2, math.floor(px.height * fit / cell.cell_height))
end

function M.place(file, width, height, done, scale, exact)
  host = host or vim.api.nvim_create_buf(false, true)
  -- iTerm draws every copy of an image at one size, so give each size its own file.
  local sized = file:gsub("%.(%w+)$", ("-%dx%d.%%1"):format(width, height))
  if not vim.uv.fs_stat(sized) then vim.uv.fs_link(file, sized) end
  local image = Snacks.image.placement.new(host, sized, { inline = true, pos = { 1, 0 } })
  image.state = function(self)
    if not self.fitted then
      self.fitted = exact and { width, height } or { M.size(self.img.file, width, height, scale) }
    end
    return { hidden = false, loc = { 1, 0, width = self.fitted[1], height = self.fitted[2] }, wins = { 0 } }
  end
  image._render = function(self, marks)
    local rows = marks[1].virt_lines or exact and marks[1].virt_text and { marks[1].virt_text }
    if rows then done(rows, self.fitted[1]) end
  end
  Snacks.image.placement.update(image)
  return image
end

-- On the dark page, a plot is shown in its dark version.
function M.themed(plot)
  return require("phd_writing").theme().paper ~= "#ffffff" and plot.night or plot.path
end

return M
