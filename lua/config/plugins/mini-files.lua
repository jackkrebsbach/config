return {
  {
    'echasnovski/mini.files',
    version = '*',
    enabled = true,
    config = function()
      -- .log stays visible on purpose
      local junk_suffixes = {
        '.aux', '.bbl', '.blg', '.fdb_latexmk', '.fls', '.out', '.pdf',
        '.synctex.gz', '.thm', '.toc', '.nav', '.snm', '.bcf', '.run.xml',
        '.idx', '.ind', '.ilg', '.lof', '.lot', '.brf', '.xdv',
      }

      local function is_junk(entry)
        if entry.name == '.DS_Store' then return true end
        if entry.fs_type == 'directory' then return false end
        for _, suffix in ipairs(junk_suffixes) do
          if vim.endswith(entry.name, suffix) then return true end
        end
        return false
      end

      local filter_hide = function(entry) return not is_junk(entry) end
      local filter_show = function(_) return true end

      require('mini.files').setup({
        content = { filter = filter_hide },
      })

      local showing_all = false
      vim.keymap.set('n', '<leader>ph', function()
        showing_all = not showing_all
        MiniFiles.refresh({
          content = { filter = showing_all and filter_show or filter_hide },
        })
      end, { desc = 'mini.files: toggle build artifacts' })

      vim.keymap.set('n', '<leader>ps', MiniFiles.open)
    end
  }
}
