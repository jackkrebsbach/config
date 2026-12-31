return {
  {
    "lervag/vimtex",
    lazy = false,
    enabled = true,
    init = function()
      vim.g.vimtex_view_method = "skim"
      vim.g.vimtex_view_automatic = 0
      vim.g.vimtex_compiler_method = "latexmk"
      vim.g.vimtex_compiler_latexmk = { options = { "-verbose", "-file-line-error", "-synctex=1", "-interaction=nonstopmode", "-e '$sleep_time = 0.2'" } }
      vim.g.vimtex_compiler_silent = 1
      vim.g.vimtex_quickfix_mode = 0
      vim.env.max_print_line = "1000"
      vim.g.vimtex_complete_close_braces = 1
      vim.g.vimtex_toc_config = { show_help = 0, show_numbers = 0, layer_status = { content = 1, label = 0, todo = 0, include = 0 } }
      -- An unmatched bracket, as in $[0, T)$, is otherwise searched for 300 ms at every key.
      vim.g.vimtex_delim_timeout, vim.g.vimtex_delim_insert_timeout = 50, 10
      -- Nothing is concealed here, and these are over 1,400 patterns to try at every spot in math.
      vim.g.vimtex_syntax_conceal = { accents = 0, cites = 0, greek = 0, math_bounds = 0, math_delimiters = 0, math_super_sub = 0, math_symbols = 0, styles = 0 }

      function ToggleCompiler()
        if vim.g.vimtex_compiler_method == "tectonic" then
          vim.g.vimtex_compiler_method = "latexmk"
        else
          vim.g.vimtex_compiler_method = "tectonic"
        end
        print("Compiler set to: " .. vim.g.vimtex_compiler_method)
      end

      vim.api.nvim_set_keymap("n", "<leader>sc", ":lua ToggleCompiler()<CR>", { noremap = true, silent = true })

      vim.keymap.set('n', '<leader>cc', function() print('Tex Compiler: ' .. vim.g.vimtex_compiler_method) end)

      -- tectonic emits traditional-format TeX errors ("! Missing $ inserted."
      -- + "l.34"), but VimTeX's quickfix parser expects -file-line-error
      -- style ("file:34: ...") and silently drops them, leaving only
      -- warnings. The raw compiler output DOES contain the real error
      -- ("error: file:line: message"), so expose it directly.
      vim.keymap.set('n', '<leader>co', '<cmd>VimtexCompileOutput<CR>',
        { noremap = true, silent = true, desc = 'VimTeX: raw compiler output (real errors)' })
      -- Parse the compile log with `pplatex` instead of VimTeX's built-in
      -- errorformat. VimTeX's default expects -file-line-error output, which
      -- tectonic does not produce, so real errors get dropped from the
      -- quickfix. pplatex understands tectonic's traditional log format.
      -- (Requires `pplatex` on PATH; installed to ~/.local/bin.)
      if vim.g.vimtex_compiler_method == "tectonic" and vim.fn.executable('pplatex') == 1 then vim.g.vimtex_quickfix_method = 'pplatex' end
      -- Only pop the quickfix list open when there are real errors, not
      -- for warning-only builds.
      vim.g.vimtex_quickfix_open_on_warning = 0
      -- Filter out warning noise only. Do NOT filter compile-failure lines
      -- (e.g. "Fatal error occurred, no output PDF file produced!"), or a
      -- failed build looks just like a successful one in the quickfix list.
      vim.g.vimtex_quickfix_ignore_filters = {
        'LaTeX hooks Warning',
        'Underfull \\hbox',
        'Overfull \\hbox',
        'LaTeX Warning: .- float specifier changed to',
        'Package hyperref Warning: Token not allowed in a PDF string',
      }
      -- Inkscape shortcuts
      local inkscape_create = function()
        local line = vim.fn.getline(".")

        ---@diagnostic disable-next-line: undefined-field
        local root = vim.b.vimtex and vim.b.vimtex.root or ''
        if root ~= '' then
          local command = string.format('.!inkscape-figures create "%s" "%s/figures/"', line, root)
          vim.cmd('silent ' .. command)
          vim.cmd('normal! <CR>')
          vim.cmd('w')
        else
          print("vimtex root is not set!")
        end
      end

      local inkscape_edit = function()
        ---@diagnostic disable-next-line: undefined-field
        local root = vim.b.vimtex and vim.b.vimtex.root or ''
        if root ~= '' then
          local command = string.format('!inkscape-figures edit "%s/figures/" > /dev/null', root)
          vim.cmd('silent ' .. command)
          vim.cmd('redraw!')
        else
          print("vimtex root is not set!")
        end
      end

      vim.keymap.set('i', '<C-f>', inkscape_create, { noremap = true, silent = true })
      vim.keymap.set('n', '<C-f>', inkscape_edit, { noremap = true, silent = true })
    end,
  }
}
