vim.b.matchparen_timeout, vim.b.matchparen_insert_timeout = 50, 10

-- bang form: `VimtexCompile` alone toggles, killing continuous mode on alternate saves
-- vim.api.nvim_create_autocmd("BufWritePost", {
--   group = vim.api.nvim_create_augroup("vimtex_compile_on_save", { clear = true }),
--   pattern = "*.tex",
--   callback = function()
--     vim.cmd("VimtexCompile!")
--   end,
-- })
