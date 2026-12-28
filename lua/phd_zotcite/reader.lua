-- Talks to the headless Zotero reader in index.lua.
local job, serial, pending = nil, 0, {}
local function warn(message)
  vim.notify(message, vim.log.levels.WARN, { title = "Zotcite" })
end

local function start()
  if job then return end
  local script = vim.fn.stdpath("config") .. "/lua/phd_zotcite/index.lua"
  local partial = ""
  job = vim.fn.jobstart({ vim.v.progpath, "--clean", "-n", "-i", "NONE", "--headless", "-l", script, require("lazy.core.config").plugins.zotcite.dir }, {
    on_stdout = function(_, lines)
      lines[1] = partial .. lines[1]
      partial = table.remove(lines)
      for _, line in ipairs(lines) do
        local reply = vim.json.decode(line)
        local cb = pending[reply.id]
        pending[reply.id] = nil
        if cb then
          if reply.error then warn(reply.error) end
          cb(reply.data)
        end
      end
    end,
    on_exit = function(_, code)
      job = nil
      for _, cb in pairs(pending) do cb(nil) end
      pending = {}
      if code ~= 0 and vim.v.exiting == vim.NIL then
        warn("Index unavailable. Check :Lazy for zotcite, sqlite3 and ~/Zotero/zotero.sqlite.")
      end
    end,
  })
  if job <= 0 then job = nil end
end

local function request(action, key, callback)
  start()
  if not job then warn("Couldn't start the Zotcite reader.") callback(nil) return end
  serial = serial + 1
  local id = serial
  pending[id] = callback
  vim.fn.chansend(job, vim.json.encode({ id = id, action = action, key = key }) .. "\n")
  return function() pending[id] = nil end
end

-- Neovim waits for the reader to finish loading before it exits. It only reads
-- a copy of the library, so stop it at once.
vim.api.nvim_create_autocmd("VimLeavePre", {
  callback = function() if job then vim.uv.kill(vim.fn.jobpid(job), "sigkill") end end,
})

return { start = start, request = request, warn = warn }
