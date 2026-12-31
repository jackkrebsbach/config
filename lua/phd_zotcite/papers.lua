-- Paper notes and the picker over the Krebsbach collection.
local api = vim.api
local request = require("phd_zotcite.reader").request
local M = {}

local function note_path(key)
  return vim.fs.joinpath(tostring(Obsidian.workspace.root), "papers", key .. ".md")
end

function M.tags(ref)
  local text = " " .. (ref.title .. " " .. (ref.abstract or "")):lower():gsub("[^%w]+", " ") .. " "
  local found = { "paper" }
  for _, rule in ipairs(dofile(vim.fs.joinpath(tostring(Obsidian.workspace.root), ".citations/tags.lua"))) do
    for i = 2, #rule do
      if text:find(" " .. rule[i] .. "s? ") then
        found[#found + 1] = rule[1]
        break
      end
    end
  end
  return found
end

function M.note(key, ref)
  local path = note_path(key)
  if api.nvim_buf_get_name(0) == path then return end
  local new = vim.uv.fs_lstat(path) == nil and vim.fn.bufloaded(path) == 0
  vim.cmd("hide edit " .. vim.fn.fnameescape(path))
  if not new or vim.bo.modified or api.nvim_buf_line_count(0) ~= 1 or api.nvim_get_current_line() ~= "" then return end
  local title = ref.title:gsub("%s+", " ")
  api.nvim_buf_set_lines(0, 0, -1, false, {
    "---", 'id: "' .. key .. '"', "aliases:", "  - " .. vim.json.encode(ref.label .. " " .. title), "tags: [" .. table.concat(M.tags(ref), ", ") .. "]", "---", "",
    "# " .. title, "", "[@" .. key .. "] · [Zotero](" .. ref.uri .. ")",
    "", "",
  })
  api.nvim_win_set_cursor(0, { 12, 0 })
end

function M.pdf(files, web)
  local function open(file)
    if file then require("phd_zotcite.beside")(web and file.web or file.path, { focus = true }) end
  end
  if #files == 1 then return open(files[1]) end
  vim.ui.select(files, { prompt = "Open PDF", format_item = function(file) return file.name end }, open)
end

function M.open(key)
  if vim.uv.fs_stat(note_path(key)) then return M.note(key) end
  request("paper", key, function(ref)
    if ref then M.note(key, ref) end
  end)
end

-- Telescope closes in insert mode, with the cursor one further. In a citation, add to it.
local function cite(key)
  local insert = api.nvim_get_mode().mode == "i"
  local row, col = unpack(api.nvim_win_get_cursor(0))
  local at = insert and col or col + 1
  for first, last in api.nvim_get_current_line():gmatch("()%[[^%[%]]*@[^%[%]]*()%]") do
    if at >= first and at <= last then
      api.nvim_win_set_cursor(0, { row, last - 1 })
      return api.nvim_put({ "; @" .. key }, "c", false, true)
    end
  end
  api.nvim_put({ "[@" .. key .. "]" }, "c", not insert, true)
end

local function show(rows)
  local actions, state = require("telescope.actions"), require("telescope.actions.state")
  local display = require("telescope.pickers.entry_display").create({
    separator = "  ", items = { { width = 1 }, { width = 28 }, { width = 4 }, { remaining = true } },
  })
  local function on(action)
    return function(prompt)
      local entry = state.get_selected_entry()
      actions.close(prompt)
      if entry then action(entry.value) end
    end
  end
  require("telescope.pickers").new({}, {
    prompt_title = "Papers",
    results_title = "Enter note · ^O PDF · ^E cite",
    finder = require("telescope.finders").new_table({
      results = rows,
      entry_maker = function(row)
        local mark = vim.uv.fs_stat(note_path(row.key)) and "●" or " "
        return {
          value = row,
          ordinal = table.concat({ row.authors, row.label[2], row.title, row.key }, " "),
          display = function()
            return display({ { mark, "String" }, { row.label[1], "Function" }, { row.label[2], "Number" }, row.title })
          end,
        }
      end,
    }),
    sorter = require("telescope.config").values.generic_sorter({}),
    previewer = require("telescope.previewers").new_buffer_previewer({
      title = "Abstract",
      define_preview = function(self, entry)
        local row = entry.value
        local text = { row.title, "", row.authors .. " (" .. row.label[2] .. ")", row.venue or "", "@" .. row.key, "" }
        vim.list_extend(text, vim.split(row.abstract or "No abstract in Zotero.", "\n"))
        api.nvim_buf_set_lines(self.state.bufnr, 0, -1, false, text)
        vim.wo[self.state.winid].wrap = true
        vim.wo[self.state.winid].linebreak = true
      end,
    }),
    attach_mappings = function(_, map)
      actions.select_default:replace(on(function(row) M.open(row.key) end))
      map({ "i", "n" }, "<C-o>", on(function(row)
        request("pdf", row.key, function(files) if files then M.pdf(files) end end)
      end))
      map({ "i", "n" }, "<C-e>", on(function(row) cite(row.key) end))
      return true
    end,
  }):find()
end

-- Every note that mentions the paper, apart from its own.
function M.mentions(key)
  require("telescope.builtin").grep_string({
    prompt_title = "Mentions of @" .. key,
    cwd = tostring(Obsidian.workspace.root),
    search = "(@|papers/)" .. key:gsub("%.", "\\.") .. [[(\.md)?\.?([^\w.-]|$)]],
    use_regex = true,
    additional_args = { "--glob=*.md", "--glob=!papers/" .. key .. ".md" },
  })
end

function M.pick()
  request("list", "", function(rows) if rows then show(rows) end end)
end

return M
