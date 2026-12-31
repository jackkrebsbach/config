return {
  {
    "L3MON4D3/LuaSnip",
    version = "v2.*", -- Replace <CurrentMajor> by the latest released major (first number of latest release)
    build = "make install_jsregexp",
    enabled = true,
    config = function()

    local ls = require("luasnip")

    ls.filetype_extend("markdown", { "tex" })
    ls.filetype_extend("quarto", { "markdown", "tex" })
    ls.filetype_extend("markdown.quarto", { "markdown", "tex" })

    ls.config.set_config({
        enable_autosnippets = true,
        store_selection_keys = "<Tab>",
      })
      
      require("luasnip").filetype_extend("markdown", {"tex"})

      -- Reload Luanip snippets
      vim.keymap.set('n', '<Leader>L',
        '<Cmd>lua require("luasnip.loaders.from_lua").load({paths = "~/.config/nvim/LuaSnip/"})<CR>')

      -- Forget deleted snippets with all their layers, or jk jumps back to them.
      local function forget()
        local nodes, buf = require("luasnip.session").current_nodes, vim.api.nvim_get_current_buf()
        local first, last = nodes[buf], nil
        while nodes[buf] and nodes[buf] ~= last do
          last = nodes[buf]
          ls.unlink_current_if_deleted()
        end
        return nodes[buf] ~= first
      end
      vim.api.nvim_create_autocmd({ "TextChanged", "InsertEnter" }, { callback = function() forget() end })

      -- An expr mapping that returns <Tab> freezes while the completion menu is open.
      local function press(keys, mode) vim.api.nvim_feedkeys(vim.keycode(keys), mode, false) end

      -- To the snippet's next stop, past a closing bracket, or else like Tab.
      vim.keymap.set("i", "jk", function()
        if ls.expandable() then return ls.expand() end
        -- A completed [[link]] replaces its brackets, and the cursor is already past them.
        local forgot = forget()
        local row, col = unpack(vim.api.nvim_win_get_cursor(0))
        local rest = vim.api.nvim_get_current_line():sub(col + 1)
        if ls.locally_jumpable(1) then
          local to = ls.jump_destination(1):get_buf_position()
          -- One bracket at a time, also when completion added the inner pair.
          local several = to[1] == row - 1 and rest:sub(1, to[2] - col):find("^[%)%]][%)%]}]+$")
          if not several then return ls.jump(1) end
        end
        if rest:find("^[%)%]}]") then return press("<C-g>U<Right>", "in") end
        if ls.jumpable(1) then return ls.jump(1) end
        if not forgot then press("<Tab>", "im") end
      end, { silent = true })

      -- A closing bracket goes over the one that came with the opening one, unless one is missing.
      for close, open in pairs({ [")"] = "(", ["]"] = "[", ["}"] = "{" }) do
        local function alone(text, bracket)
          return select(2, text:gsub("%b" .. open .. close, ""):gsub("%" .. bracket, ""))
        end
        vim.keymap.set("i", close, function()
          forget()
          local row, col = unpack(vim.api.nvim_win_get_cursor(0))
          local line = vim.api.nvim_get_current_line()
          local before, rest = line:sub(1, col), line:sub(col + 1)
          if rest:sub(1, 1) ~= close or alone(before, open) > alone(rest, close) then return press(close, "in") end
          if ls.locally_jumpable(1) and vim.deep_equal(ls.jump_destination(1):get_buf_position(), { row - 1, col + 1 }) then return ls.jump(1) end
          press("<C-g>U<Right>", "in")
        end, { silent = true })
      end

      vim.keymap.set("s", "jk", function()
        if ls.jumpable(1) then ls.jump(1) else press("<Tab>", "im") end
      end, { silent = true })

      vim.api.nvim_set_keymap("i", "<S-Tab>", "luasnip#jumpable(-1) ? '<Plug>luasnip-jump-prev' : '<S-Tab>'",
        { expr = true, silent = true })

      vim.api.nvim_set_keymap("s", "<S-Tab>", "luasnip#jumpable(-1) ? '<Plug>luasnip-jump-prev' : '<S-Tab>'",
        { expr = true, silent = true })
    end
  }

}
