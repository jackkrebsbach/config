return {
  {
    "obsidian-nvim/obsidian.nvim",
    version = "*",
    lazy = false,
    enabled = true,
    dependencies = { "nvim-telescope/telescope.nvim" },
    opts = function()
      return {
        legacy_commands = false,
        workspaces = {
          { name = "phd", path = "~/Documents/phd/vault" },
        },
        picker = { name = "telescope.nvim" },
        daily_notes = { folder = "daily", template = "daily.md" },
        templates = { folder = "templates", substitutions = { todos = function(ctx) return require("utils.todos").unfinished(ctx) end } },
        note_id_func = require("obsidian.builtin").title_id,
        ui = { ignore_conceal_warn = true },
        checkbox = { create_new = false, order = { " ", "x" } },
        callbacks = {
          enter_note = function() vim.opt_local.conceallevel = 2 end,
        },
      }
    end,
    keys = {
      { "<leader>oo", "<cmd>Obsidian quick_switch<CR>", desc = "Obsidian: open note" },
      { "<leader>on", "<cmd>Obsidian new<CR>", desc = "Obsidian: new note" },
      { "<leader>os", "<cmd>Obsidian search<CR>", desc = "Obsidian: search text" },
      { "<leader>ot", "<cmd>Obsidian today<CR>", desc = "Obsidian: today's note" },
      { "<leader>oa", function() require("utils.todos").add() end, desc = "Add a to-do to today's note" },
      { "<leader>ob", "<cmd>Obsidian backlinks<CR>", desc = "Obsidian: backlinks" },
    },
  },
}
