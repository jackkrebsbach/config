-- Lazy installs Zotcite. Its database reader runs in a separate Neovim,
-- keeping startup, input and the vault's bibliography files independent.
local api = vim.api
local reader = require("phd_zotcite.reader")
local request, warn = reader.request, reader.warn

local function citekey()
  local line = api.nvim_get_current_line()
  local col = api.nvim_win_get_cursor(0)[2] + 1
  for first, key, last in line:gmatch("()@([%w][%w._%-]*)()") do
    if col >= first - 1 and col <= last then return (key:gsub("%.$", "")) end
  end
  return api.nvim_buf_get_name(0):match("/papers/([%w._%-]+)%.md$")
end

local function paper(root, key, ref)
  local path = vim.fs.joinpath(root, "papers", key .. ".md")
  if api.nvim_buf_get_name(0) == path then return end
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local new = vim.uv.fs_lstat(path) == nil and vim.fn.bufloaded(path) == 0
  vim.cmd("hide edit " .. vim.fn.fnameescape(path))
  if not new or vim.bo.modified or api.nvim_buf_line_count(0) ~= 1 or api.nvim_get_current_line() ~= "" then return end
  api.nvim_buf_set_lines(0, 0, -1, false, {
    "---", 'id: "' .. key .. '"', "aliases: []", "tags: [paper]", "---", "",
    "# " .. ref.title:gsub("%s+", " "), "", "[@" .. key .. "] · [Zotero](" .. ref.uri .. ")",
    "", "## Summary", "", "", "## Connections", "", "", "## Highlights", "",
  })
  api.nvim_win_set_cursor(0, { 12, 0 })
end

local function open_pdf(files)
  local function open(file)
    if file then require("phd_zotcite.beside")(file.path) end
  end
  if #files == 1 then return open(files[1]) end
  vim.ui.select(files, { prompt = "Open PDF", format_item = function(file) return file.name end }, open)
end

local function attach(buf, root)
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
  map("o", "pdf", "Open PDF beside the note", open_pdf)
  map("n", "paper", "Open or create paper note", function(ref, key) paper(root, key, ref) end)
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
        attach(ev.buf, tostring(Obsidian.workspace.root))
      end,
    })
  end,
}
