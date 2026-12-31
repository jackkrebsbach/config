-- One row per step. Drawing can take longer than steps take to arrive, so every
-- redraw moves by all that came in since the last one.
local usual = "ver:1,hor:6"
vim.o.mousescroll = usual
local keys = function(text) return vim.api.nvim_replace_termcodes(text, true, true, true) end
local down, up, back = keys("<ScrollWheelDown>"), keys("<ScrollWheelUp>"), keys("<Cmd>set mousescroll=" .. usual .. "<CR>")
local steps, waiting = 0, false

local function scroll()
  local by = steps
  steps, waiting = 0, false
  if by == 0 then return end
  vim.o.mousescroll = ("ver:%d,hor:6"):format(math.abs(by))
  vim.api.nvim_feedkeys((by > 0 and down or up) .. back, "n", false)
end

for key, by in pairs({ ["<ScrollWheelDown>"] = 1, ["<ScrollWheelUp>"] = -1 }) do
  vim.keymap.set({ "n", "x", "i" }, key, function()
    steps = steps + by
    if not waiting then vim.schedule(scroll) end
    waiting = true
  end)
end
