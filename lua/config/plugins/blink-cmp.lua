return {
  {
    'saghen/blink.cmp',
    dependencies = {
      'L3MON4D3/LuaSnip', version = 'v2.*',
      'krissen/blink-cmp-bibtex',
    },
    enabled = true,
    version = '*',
    opts = {
      keymap = {
        preset = 'default',
        ["<CR>"] = { function(cmp) if vim.bo.filetype ~= "studio_input" and require("studio.match").python(0) then return cmp.select_and_accept() end end, 'fallback' },
        ["<Tab>"] = { 'select_and_accept', 'fallback' },
        ['<C-space>'] = { function(cmp) cmp.show({ providers = { 'snippets' } }) end },
      },
      appearance = {
        use_nvim_cmp_as_default = true,
        nerd_font_variant = 'mono'
      },

      snippets = { preset = 'luasnip' },
      sources = {
        default = { 'lsp', 'path', 'snippets', 'bibtex' },
        per_filetype = {
          tex = { inherit_defaults = true, 'vimtex' },
        },
        providers = {
          snippets = {
            opts = { show_autosnippets = false },
          },
          bibtex = {
            name = 'bibtex',
            module = 'blink-cmp-bibtex',
          },
          vimtex = {
            name = 'vimtex',
            module = 'blink.cmp.sources.complete_func',
            opts = {
              complete_func = function() return vim.bo.omnifunc end,
            },
          },
        },
      },
      signature = { enabled = true }
    },
    opts_extend = { "sources.default" }
  }
}
