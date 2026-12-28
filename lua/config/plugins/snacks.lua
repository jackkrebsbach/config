return {
  {
    "folke/snacks.nvim",
    priority = 1000,
    lazy = false,
    enabled = true,
    init = function()
      -- iTerm2 supports kitty graphics, but snacks doesn't detect it
      if vim.env.TERM_PROGRAM == "iTerm.app" then
        vim.env.SNACKS_GHOSTTY = "true"
      end
      -- keep inline math out of .tex buffers
      vim.api.nvim_create_autocmd("FileType", {
        pattern = "tex",
        callback = function(args) vim.b[args.buf].snacks_image_attached = true end,
      })
    end,
    opts = {
      image = {
        resolve = function(path, src)
          local api = require("obsidian.api")
          if api.path_is_note(path) then
            return api.resolve_attachment_path(src)
          end
        end,
        math = { latex = { font_size = "normalsize" } },
      },
    },
    config = function(_, opts)
      require("snacks").setup(opts)
      require("utils.snacks_math").setup()
    end,
  },
}
