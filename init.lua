-- LuaJIT keeps running out of room for compiled code here and starts over, which
-- costs more than it saves.
jit.off()

if vim.g.vscode then
  -- VSCode/Positron Neovim Extension - Minimal Config
  vim.opt.clipboard = "unnamedplus"

  -- Highlight when yanking (copying) text
  vim.api.nvim_create_autocmd('TextYankPost', {
    desc = 'Highlight when yanking (copying) text',
    group = vim.api.nvim_create_augroup('vscode-highlight-yank', { clear = true }),
    callback = function()
      vim.highlight.on_yank({ timeout = 200 })
    end,
  })

else
  -- Ordinary Neovim
  -- iTerm takes 0.2 s to pass on a new size, so ask for the smaller letters of
  -- LaTeX files (see after/plugin/phd-writing.lua) before anything loads, and for
  -- the PDF if it was open last time.
  if vim.env.TERM_PROGRAM == "iTerm.app" and not vim.env.TMUX and vim.fn.argv(0):find("%.tex$") and #vim.api.nvim_list_uis() > 0 then
    local pane = require("tex.pane")
    vim.g.asked_small = { vim.o.columns, vim.o.lines, pane.left(vim.fn.fnamemodify(vim.fn.argv(0), ":p")) and pane.start() or false }
    vim.api.nvim_ui_send(("\027]1337;SetProfileProperty=Normal Font=%s;Non Ascii Font=%s\007"):format(
      vim.base64.encode('"JetBrainsMono-Medium 13"'), vim.base64.encode('"MesloLGLDZNFM-Regular 11"')))
  end
  vim.g.quiet_code = true
  require("config.lazy")
  -- Lazy-load snippets, i.e. only load when required, e.g. for a given filetype
  require("luasnip.loaders.from_lua").lazy_load({ paths = { "~/.config/nvim/LuaSnip/" } })

  local set = vim.opt

  set.shiftwidth = 4
  set.number = true
  set.relativenumber = true
  set.clipboard = "unnamedplus"
  set.jumpoptions = "clean,view"
  require("utils.wheel")


  -- Spelling
  -- vim.opt_local.spell = true
  -- Create mapping for auto-correction while in insert mode
  -- <C-l> will correct the last misspelled word and return to insert mode
  -- vim.keymap.set('i', '<C-l>', '<c-g>u<Esc>[s1z=`]a<c-g>u', { silent = true })

  -- Comments
  vim.keymap.set("n", "<leader>/", "gcc", { desc = "toggle comment", remap = true })
  vim.keymap.set("v", "<leader>/", "gc", { desc = "toggle comment", remap = true })

  -- Fix for tree-sitter highlight error
  vim.hl = vim.highlight

  -- Clear Highlight
  vim.api.nvim_set_keymap("n", "<CR>", ":noh<CR><CR>", { noremap = true, silent = true })

  -- Prevent jumping
  vim.opt.signcolumn = "yes:1"

  -- Source lines of code/file
  vim.keymap.set("n", "<space><space>x", "<cmd>source %<CR>")
  vim.keymap.set("n", "<space>x", ":.lua<CR>")
  vim.keymap.set("v", "<space>x", ":lua<CR>")

  -- Where these don't apply they would type into the file, or replace a letter.
  for where, keys in pairs({
    ["notes"] = "op cp cr zo zO zn zb zh", ["notes and .tex files"] = "oe", ["code files and notebooks"] = "rj rn rs rc rp rv rP r[ r]",
    ["notes, code files and notebooks"] = "rl rr ra ru ri rx ro", ["notes, code files, notebooks and .tex files"] = "of ow ol",
  }) do
    for key in keys:gmatch("%S+") do
      vim.keymap.set({ "n", "x" }, "<leader>" .. key, function() vim.notify("Space " .. key:gsub("(.)", "%1 ") .. "works in " .. where) end)
    end
  end

  --Quick fix cycle
  vim.keymap.set("n", "<M-j>", "<cmd>cnext<CR>")
  vim.keymap.set("n", "<M-k>", "<cmd>cprev<CR>")

  -- LSP references
  vim.keymap.set('n', 'grn', vim.lsp.buf.rename)
  vim.keymap.set('n', 'gra', vim.lsp.buf.code_action)
  vim.keymap.set('n', 'grr', vim.lsp.buf.references)
  vim.keymap.set('i', '<C-s>', vim.lsp.buf.signature_help)

  -- Highlight when yanking (copying) text
  vim.api.nvim_create_autocmd('TextYankPost', {
    desc = 'Highlight when yanking (copying) text',
    group = vim.api.nvim_create_augroup('kickstart-highlight-yank', { clear = true }),
    callback = function()
      vim.highlight.on_yank()
    end,
  })
end
