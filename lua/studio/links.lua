-- Follow links in a notebook's text.
local M = {}
local api = vim.api

local function links(row, line, nb)
  local found = {}
  if nb.inside[row] or nb.quoted[row] then return found end
  local function blank(text) return (" "):rep(#text) end
  line = line:gsub("`[^`]*`", blank)
  for first, url, last in line:gmatch("()%[[^%]]*%]%(([^%s)]+)[^)]*%)()") do table.insert(found, { first, last - 1, url }) end
  line = line:gsub("%[[^%]]*%]%([^)]*%)", blank)
  for first, url, last in line:gmatch("()(https?://[^%s<>)]*[%w/])()") do table.insert(found, { first, last - 1, url }) end
  table.sort(found, function(a, b) return a[1] < b[1] end)
  return found
end

local function slug(text) return (text:lower():gsub("[^%w%s_-]", ""):gsub("%s+", "-")) end

local function go_to(anchor)
  for row, line in ipairs(api.nvim_buf_get_lines(0, 0, -1, false)) do
    local heading = line:match("^#+%s+(.-)%s*$")
    if heading and slug(heading) == slug(vim.uri_decode(anchor)) then
      api.nvim_win_set_cursor(0, { row, 0 })
      return vim.cmd("normal! zt")
    end
  end
  vim.notify("No heading called " .. anchor .. ".", vim.log.levels.WARN)
end

local function open(url)
  if url:find("^https://") and vim.env.ITERM_SESSION_ID then return require("phd_zotcite.beside")((url:gsub("'", "%%27")), { focus = true }) end
  if url:find("^%a[%w+.-]*:") then return vim.ui.open(url) end
  local path, anchor = url:match("^([^#]*)#?(.*)$")
  if path ~= "" then vim.cmd.edit(vim.fn.fnameescape(vim.fs.normalize(vim.fs.joinpath(vim.fs.dirname(api.nvim_buf_get_name(0)), vim.uri_decode(path))))) end
  if path == "" then vim.cmd("normal! m'") end
  if anchor ~= "" then go_to(anchor) end
end

function M.follow(nb)
  local row, col = unpack(api.nvim_win_get_cursor(0))
  for _, link in ipairs(links(row, api.nvim_get_current_line(), nb)) do
    if col + 1 >= link[1] and col + 1 <= link[2] then return open(link[3]) end
  end
  vim.cmd.nohlsearch()
  vim.cmd("normal! \r")
end

function M.jump(nb, by)
  local row, col = unpack(api.nvim_win_get_cursor(0))
  local lines = api.nvim_buf_get_lines(0, 0, -1, false)
  for at = row, by > 0 and #lines or 1, by do
    local found = links(at, lines[at], nb)
    for i = by > 0 and 1 or #found, by > 0 and #found or 1, by do
      if at ~= row or (found[i][1] - col) * by > 0 then
        return api.nvim_win_set_cursor(0, { at, found[i][1] })
      end
    end
  end
end

return M
