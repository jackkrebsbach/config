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
        note = { template = vim.fn.stdpath("config") .. "/templates/note.md" },
        checkbox = { create_new = false, order = { " ", "x" } },
        callbacks = {
          enter_note = function() vim.opt_local.conceallevel = 2 end,
        },
      }
    end,
    config = function(_, opts)
      require("obsidian").setup(opts)
      -- Right after a prompt or a reload, a message would wait for Enter.
      local log = require("obsidian.log")
      local show = log.log
      log.log = function(...)
        local message = { ... }
        vim.defer_fn(function()
          vim.cmd.redraw()
          show(unpack(message))
        end, 50)
      end
      -- Notes made from a link go to concepts/.
      local note = require("obsidian.note")
      local resolve = note._resolve_id_path
      note._resolve_id_path = function(o, ...)
        if o.source_path and not o.dir then o = vim.tbl_extend("force", o, { dir = "concepts" }) end
        return resolve(o, ...)
      end
    end,
    keys = {
      { "<leader>oo", "<cmd>Obsidian quick_switch<CR>", desc = "Obsidian: open note" },
      { "<leader>on", "<cmd>Obsidian new<CR>", desc = "Obsidian: new note" },
      { "<leader>os", "<cmd>Obsidian search<CR>", desc = "Obsidian: search text" },
      { "<leader>ot", function() require("utils.meetings").today() end, desc = "Obsidian: today's note" },
      { "<leader>om", function() require("utils.meetings").new() end, desc = "Meeting note" },
      { "<leader>oW", function() require("utils.weeks").open(vim.v.count) end, desc = "This week's note" },
      { "<leader>oa", function() require("utils.todos").add() end, desc = "Add a to-do to today's note" },
      { "<leader>ob", "<cmd>Obsidian backlinks<CR>", desc = "Obsidian: backlinks" },
    },
  },
}
