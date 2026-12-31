-- Scroll just far enough to show the rows drawn below a line near the bottom of the window.
return function(line, below)
  local info, at, here = vim.fn.getwininfo(vim.api.nvim_get_current_win())[1], vim.fn.winline(), vim.fn.line(".")
  if here < line then below = below + vim.api.nvim_win_text_height(0, { start_row = here, end_row = line - 1 }).all end
  local by = math.min(at + below - info.height, at - info.winbar - 1 - vim.wo.scrolloff)
  if by > 0 then vim.cmd("normal! " .. by .. "\5") end
end
