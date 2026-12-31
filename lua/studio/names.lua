-- Warnings for R code, found by names.R. One R process checks everything.
local M, api = {}, vim.api
local space = api.nvim_create_namespace("studio.names")
local script = debug.getinfo(1, "S").source:sub(2):gsub("lua$", "R")
local job, busy, rest
local wanted, checked, watched = {}, {}, {}

local send
local function finish(found)
  local done = busy
  busy = nil
  if watched[done.buf] then
    if api.nvim_buf_get_changedtick(done.buf) == done.tick then vim.diagnostic.set(space, done.buf, found) else M.check(done.buf) end
  end
  send()
end

local function start()
  local found, text = {}, ""
  job = vim.system({ "Rscript", script, "serve" }, { stdin = true, text = true, stdout = vim.schedule_wrap(function(_, data)
    text = text .. (data or "")
    for line in text:gmatch("([^\n]*)\n") do
      local row, col, end_row, end_col, level, message = line:match("^@ (%d+) (%d+) (%d+) (%d+) (%d) (.-) *$")
      if row then
        table.insert(found, { lnum = row - 1, col = tonumber(col), end_lnum = end_row - 1, end_col = tonumber(end_col), severity = tonumber(level), message = message })
      elseif line:find("^@done") then
        local all = found
        found = {}
        finish(all)
      end
    end
    text = text:match("[^\n]*$")
  end) }, vim.schedule_wrap(function()
    -- It stops when a package was installed again, to read the new one.
    job = nil
    if busy and not busy.again then
      wanted[busy.buf], busy = wanted[busy.buf] or vim.tbl_extend("force", busy, { again = true }), nil
      send()
    end
  end))
end

function send()
  local buf, next_up = next(wanted)
  if busy or not buf then return end
  wanted[buf], busy = nil, next_up
  if not job then start() end
  job:write(next_up.text)
end

function M.check(buf)
  local tick = api.nvim_buf_get_changedtick(buf)
  if checked[buf] == tick or api.nvim_get_mode().mode:find("^i") then return end
  checked[buf] = tick
  local name = api.nvim_buf_get_name(buf)
  local text = { tostring(tick), name:find("%.[Rr]$") and name or vim.fs.dirname(name) .. "/note" }
  for _, block in ipairs(watched[buf](buf)) do
    if #block.lines > 0 then
      table.insert(text, block.first .. " " .. #block.lines)
      vim.list_extend(text, block.lines)
    end
  end
  wanted[buf] = { buf = buf, tick = tick, text = table.concat(text, "\n") .. "\n0 0\n" }
  send()
end

-- blocks() gives the first line and the lines of each piece of R code.
function M.watch(buf, blocks)
  if watched[buf] then return M.check(buf) end
  watched[buf] = blocks
  require("studio.pyrefly").show(space)
  rest = rest or assert(vim.uv.new_timer())
  local group = api.nvim_create_augroup("StudioNames" .. buf, {})
  api.nvim_create_autocmd({ "TextChanged", "InsertLeave", "BufWritePost" }, { group = group, buffer = buf, callback = function()
    rest:start(80, 0, vim.schedule_wrap(function() if watched[buf] and api.nvim_buf_is_valid(buf) then M.check(buf) end end))
  end })
  api.nvim_create_autocmd("BufWipeout", { group = group, buffer = buf, callback = function() watched[buf], wanted[buf], checked[buf] = nil, nil, nil end })
  M.check(buf)
end

return M
