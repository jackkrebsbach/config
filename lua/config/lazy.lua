-- Bootstrap lazy.nvim
local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not (vim.uv or vim.loop).fs_stat(lazypath) then
  local lazyrepo = "https://github.com/folke/lazy.nvim.git"
  local out = vim.fn.system({ "git", "clone", "--filter=blob:none", "--branch=stable", lazyrepo, lazypath })
  if vim.v.shell_error ~= 0 then
    vim.api.nvim_echo({
      { "Failed to clone lazy.nvim:\n", "ErrorMsg" },
      { out,                            "WarningMsg" },
      { "\nPress any key to exit..." },
    }, true, {})
    vim.fn.getchar()
    os.exit(1)
  end
end

-- Put lazy into the runtime path for NeoVim
vim.opt.rtp:prepend(lazypath)

-- Make sure to setup `mapleader` and `maplocalleader` before
-- loading lazy.nvim so that mappings are correct.
-- This is also a good place to setup other settings (vim.opt)
vim.g.mapleader = " "
vim.g.maplocalleader = "\\"

-- Setup lazy.nvim
require("lazy").setup({
  spec = {
    { import = "config.plugins" },
  },
  install = { colorscheme = { "habamax" } },
  -- Notify updates once a week
  checker = { enabled = false, notify = false, frequency = 60 * 60 * 24 * 7 }
})
-- lazy's own checker also runs git at every start, which holds up the first keys,
-- and its notice waits for Enter.
vim.api.nvim_create_autocmd("User", { pattern = "VeryLazy", once = true, callback = function() require("lazy.manage.checker").schedule() end })
vim.api.nvim_create_autocmd("User", { pattern = "LazyCheck", callback = vim.schedule_wrap(function()
  local count = #require("lazy.manage.checker").updated
  if count > 0 then vim.notify(("Plugin updates: %d. Install with :Lazy update"):format(count)) end
end) })
