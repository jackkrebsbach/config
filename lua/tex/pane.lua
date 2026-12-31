-- The pane with the PDF, and where each paper was left. Used before anything
-- else is loaded, so that the pane is there when the text is.
local M = { panes = 0, on = {} }
local fn, uv = vim.fn, vim.uv
local kept, shell = fn.stdpath("state") .. "/tex-last.json", (vim.env.ITERM_SESSION_ID or ""):gsub("^.*:", "")
local viewer = "/Applications/Positron.app/Contents/Resources/app/extensions/positron-pdf-server/pdfjs-dist"

function M.last()
  return uv.fs_stat(kept) and vim.json.decode(table.concat(fn.readfile(kept))) or { files = {}, papers = {}, panes = {} }
end

-- The paper a file belongs to, if its PDF was open last time.
function M.left(file)
  local all = M.last()
  local tex = (all.files[file] or {}).tex
  return (all.papers[tex] or {}).open and tex
end

function M.save(files, tex, paper)
  local all, pane = M.last(), vim.g.phd_pane
  for name, file in pairs(files) do all.files[name] = file end
  if tex then all.papers[tex] = paper end
  if M.open and pane and pane.path == M.url then all.panes[shell] = { id = pane.id, port = M.port, key = M.key, time = os.time() } end
  for id, one in pairs(all.panes) do if one.time < os.time() - 30 * 86400 then all.panes[id] = nil end end
  fn.writefile({ vim.json.encode(all) }, kept)
end

local function free(port)
  local probe = uv.new_tcp()
  probe:bind("127.0.0.1", port)
  local name = probe:getsockname()
  probe:close()
  return name and name.port
end

-- True if a new pane is on its way. The pane from last time finds its own way back.
function M.start()
  local old = M.last().panes[shell]
  local port = old and free(old.port)
  M.port, M.key, M.open, M.asked = port or free(0), port and old.key or vim.text.hexencode(uv.random(9)), true, uv.now()
  M.url = ("http://127.0.0.1:%d/%s/"):format(M.port, M.key)
  if port then vim.g.phd_pane = { id = old.id, path = M.url } end
  local rest = ""
  M.job = fn.jobstart({ fn.stdpath("data") .. "/phd-cells/bin/python", fn.stdpath("config") .. "/lua/tex/server.py", viewer, tostring(M.port), M.key }, {
    on_stdout = function(_, data)
      data[1] = rest .. data[1]
      rest = table.remove(data)
      for _, line in ipairs(data) do
        local event = vim.json.decode(line)
        if event.panes then M.panes, M.open = event.panes, event.panes > 0 end
        M.on(event)
      end
    end,
  })
  require("phd_zotcite.beside")(M.url, { keep = true })
  return not port
end

function M.show()
  if not M.job then return M.start() end
  if M.panes > 0 or uv.now() - M.asked < 2000 then return end
  M.open, M.asked = true, uv.now()
  require("phd_zotcite.beside")(M.url)
end

return M
