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
        ["<CR>"] = { function(cmp)
          if vim.bo.filetype ~= "studio_input" and require("studio.match").python(0) or vim.bo.filetype == "tex" and require("tex.complete").inside() then return cmp.select_and_accept() end
        end, 'fallback' },
        ["<Tab>"] = { 'select_and_accept', function(cmp) if vim.bo.filetype == "tex" and require("luasnip").locally_jumpable(1) then return cmp.snippet_forward() end end, 'fallback' },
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
          tex = function()
            local kind = require("tex.complete").inside()
            if not kind then return { inherit_defaults = true, "vimtex" } end
            return { kind == "vimtex" and "vimtex" or "tex" }
          end,
        },
        providers = {
          -- "[[gauss]] (create)" matches best, but belongs below the notes that exist.
          lsp = {
            transform_items = function(_, items)
              for _, item in ipairs(items) do
                if (item.command or {}).command == "obsidian.write_note" then item.score_offset = -100 end
              end
              return items
            end,
          },
          snippets = {
            opts = { show_autosnippets = false },
          },
          bibtex = {
            name = 'bibtex',
            module = 'blink-cmp-bibtex',
          },
          tex = {
            name = 'tex',
            module = 'tex.complete',
          },
          vimtex = {
            name = 'vimtex',
            module = 'tex.commands',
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
