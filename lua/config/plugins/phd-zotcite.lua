-- Lazy installs Zotcite. Its database reader runs in a separate Neovim,
-- keeping startup, input and the vault's bibliography files independent.
local api = vim.api
local reader = require("phd_zotcite.reader")
local papers = require("phd_zotcite.papers")
local request, warn = reader.request, reader.warn

local function cited()
  local line = api.nvim_get_current_line()
  local col = api.nvim_win_get_cursor(0)[2] + 1
  for _, pattern in ipairs({ "()%[*@([%w][%w._%-]*)%]*()", "()%[%[papers/([%w][%w._%-]*)%]%]()" }) do
    for first, key, last in line:gmatch(pattern) do
      if col >= first and col < last then return (key:gsub("%.md$", ""):gsub("%.$", "")) end
    end
  end
end
local function citekey()
  return cited() or api.nvim_buf_get_name(0):match("/papers/([%w._%-]+)%.md$")
end

local function attach(buf)
  -- obsidian.nvim maps Enter again each time a note is entered.
  vim.keymap.set("n", "<CR>", function()
    local key = cited()
    if not key then
      vim.schedule(vim.cmd.nohlsearch)
      return require("obsidian.actions").smart_action()
    end
    vim.schedule(function() papers.open(key) end)
    return ""
  end, { expr = true, buffer = buf, desc = "Open citation, link or checkbox" })
  if vim.b[buf].phd_citations then return end
  vim.b[buf].phd_citations = true
  local function map(lhs, action, desc, apply)
    vim.keymap.set("n", "<leader>z" .. lhs, function()
      local key = citekey()
      if not key then return warn("Put the cursor on an @citation or open a paper note.") end
      local win, tick, row = api.nvim_get_current_win(), api.nvim_buf_get_changedtick(buf), api.nvim_win_get_cursor(0)[1]
      request(action, key, function(data)
        if not data or api.nvim_get_current_win() ~= win or api.nvim_get_current_buf() ~= buf then return end
        if tick ~= api.nvim_buf_get_changedtick(buf) then return warn("Note changed. Try again.") end
        apply(data, key, row)
      end)
    end, { buffer = buf, desc = desc })
  end
  map("o", "pdf", "Open PDF beside the note", function(files) papers.pdf(files) end)
  map("O", "pdf", "Open in Zotero's web reader", function(files) papers.pdf(files, true) end)
  map("n", "paper", "Open or create paper note", function(ref, key) papers.note(key, ref) end)
  vim.keymap.set("n", "<leader>zb", function()
    local key = citekey()
    if not key then return warn("Put the cursor on an @citation or open a paper note.") end
    papers.mentions(key)
  end, { buffer = buf, desc = "Find where this paper is cited" })
  map("h", "highlights", "Insert Zotero highlights below cursor", function(lines, _, row)
    local current = table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
    if current:find(table.concat(lines, "\n"), 1, true) then return warn("These highlights are already in this note.") end
    api.nvim_buf_set_lines(buf, row, row, false, lines)
  end)
end

return {
  "jalvesaq/zotcite",
  lazy = true,
  module = false,
  init = function()
    vim.keymap.set("n", "<leader>zp", papers.pick, { desc = "Find a paper" })
    vim.keymap.set("n", "<leader>zq", function() require("phd_zotcite.beside")() end, { desc = "Close the PDF pane" })
    vim.keymap.set("n", "<leader>za", function() require("phd_zotcite.add")() end, { desc = "Add a paper to Zotero" })
    local registered = false
    api.nvim_create_autocmd("User", {
      pattern = "ObsidianNoteEnter",
      group = api.nvim_create_augroup("PhdCitations", {}),
      callback = function(ev)
        if not Obsidian or Obsidian.workspace.name ~= "phd" or vim.bo[ev.buf].filetype ~= "markdown" then return end
        if not registered then
          local blink = require("blink.cmp")
          blink.add_source_provider("phd_zotcite", {
            name = "Zotero", module = "phd_zotcite.blink", opts = { request = request },
            async = true, score_offset = 8, enabled = function() return vim.b.phd_citations == true end,
          })
          blink.add_filetype_source("markdown", "phd_zotcite")
          registered = true
          -- Let the note draw first. A citation typed sooner starts it immediately.
          vim.defer_fn(function()
            if vim.b.phd_citations and vim.v.exiting == vim.NIL then reader.start() end
          end, 450)
        end
        attach(ev.buf)
      end,
    })
  end,
}
