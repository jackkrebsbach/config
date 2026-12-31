-- Spelling as on Overleaf: a mark under the word, corrections on a right-click.
local M = {}
local api, fn = vim.api, vim.fn

-- VimTeX knows what is text; tree-sitter would have dt and [htbp] checked too.
function M.setup()
  vim.g.vimtex_syntax_nospell_comments = 1
  api.nvim_create_autocmd("BufReadPre", { pattern = "*.tex", once = true, callback = function()
    local query = {}
    for _, file in ipairs(vim.treesitter.query.get_files("latex", "highlights")) do vim.list_extend(query, fn.readfile(file)) end
    vim.treesitter.query.set("latex", "highlights", (table.concat(query, "\n"):gsub("@spell", "@_spell")))
  end })
end

local function corrections(bad)
  if bad:find(" ") then return { bad:match("^%S+") } end
  local words, split = {}, nil
  for _, word in ipairs(fn.spellsuggest(bad, 25)) do
    if word:find("'") and not bad:find("'") then
    elseif not word:find(" ") then table.insert(words, word)
    elseif not split and word:gsub(" ", "") == bad and word:find("^%S%S+ %S%S+$") then split = word end
  end
  words = vim.list_slice(words, 1, split and 5 or 6)
  table.insert(words, split)
  return words
end

local open
function M.pick(choice)
  if choice == 0 then return vim.cmd("silent spellgood " .. open.bad) end
  api.nvim_buf_set_text(0, open.row - 1, open.col, open.row - 1, open.col + #open.bad, { open.words[choice] })
end

-- The menu for the marked word under the cursor, if it is one.
function M.menu()
  local at = api.nvim_win_get_cursor(0)
  local bad = fn.spellbadword()[1]
  local row, col = unpack(api.nvim_win_get_cursor(0))
  if bad == "" or row ~= at[1] or at[2] < col or at[2] >= col + #bad then
    api.nvim_win_set_cursor(0, at)
    return false
  end
  open = { bad = bad, row = row, col = col, words = corrections(bad) }
  vim.cmd("silent! aunmenu Spelling")
  local function add(name, choice)
    for _, mode in ipairs({ "n", "i" }) do vim.cmd(("%snoremenu Spelling.%s <Cmd>lua require('tex.spell').pick(%d)<CR>"):format(mode, name:gsub("[ .\\|]", "\\%0"), choice)) end
  end
  for i, word in ipairs(open.words) do add(word, i) end
  if not bad:find(" ") then
    if #open.words > 0 then vim.cmd("anoremenu Spelling.-1- <Nop>") end
    add("Add to dictionary", 0)
  end
  -- Enter is :noh<CR><CR> elsewhere; its second half would move on to the next line.
  vim.keymap.set("n", "<CR>", "<CR>", { buffer = 0 })
  vim.cmd("popup Spelling")
  vim.keymap.del("n", "<CR>", { buffer = 0 })
  return true
end

local usual = api.nvim_replace_termcodes("<RightMouse>", true, true, true)
function M.attach(buf)
  vim.bo[buf].spelllang, vim.bo[buf].spellcapcheck = "en_us,more", ""
  vim.bo[buf].spellfile = fn.stdpath("config") .. "/spell/en.utf-8.add"
  vim.keymap.set({ "n", "i" }, "<RightMouse>", function()
    local mouse = fn.getmousepos()
    if mouse.winid == api.nvim_get_current_win() and mouse.line > 0 then
      api.nvim_win_set_cursor(0, { mouse.line, mouse.column - 1 })
      if M.menu() then return end
    end
    api.nvim_feedkeys(usual, "n", false)
  end, { buffer = buf })
  vim.keymap.set("n", "z=", M.menu, { buffer = buf, desc = "Correct the spelling" })
  for _, key in ipairs({ "zg", "zug" }) do vim.keymap.set("n", key, "<Cmd>silent normal! " .. key .. "<CR>", { buffer = buf }) end
end

return M
