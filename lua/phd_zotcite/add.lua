-- Add a paper to the Krebsbach collection through Zotero's local connector,
-- so Zotero syncs it and Better BibTeX gives it a key.
local request = require("phd_zotcite.reader").request
local zotero = "http://127.0.0.1:23119/connector/"

local function say(text, level) vim.notify(text, level or vim.log.levels.INFO, { title = "Zotero" }) end

-- These wait inside the coroutine started at the bottom.
local function wait(start)
  local co = coroutine.running()
  start(vim.schedule_wrap(function(...) assert(coroutine.resume(co, ...)) end))
  return coroutine.yield()
end
local function curl(...)
  local args = { "curl", "-sSL", "--max-time", "90", "-w", "\n%{http_code}", ... }
  local result = wait(function(done) vim.system(args, { text = true }, done) end)
  local body, code = result.stdout:match("^(.*)\n(%d+)$")
  return tonumber(code), body, result.stderr
end
local function ask(action, key) return wait(function(done) request(action, key, done) end) end
local function choose(items, opts) return wait(function(done) vim.ui.select(items, opts, done) end) end
local function post(endpoint, data)
  return curl("-H", "Content-Type: application/json", "--data-binary", vim.json.encode(data), zotero .. endpoint)
end

local types = {
  ["article-journal"] = "journalArticle", ["journal-article"] = "journalArticle",
  article = "preprint", ["posted-content"] = "preprint",
  ["paper-conference"] = "conferencePaper", ["proceedings-article"] = "conferencePaper",
  book = "book", monograph = "book", ["edited-book"] = "book", ["reference-book"] = "book",
  chapter = "bookSection", ["book-chapter"] = "bookSection",
  thesis = "thesis", dissertation = "thesis", report = "report", dataset = "dataset",
}
local venue = { journalArticle = "publicationTitle", conferencePaper = "proceedingsTitle", bookSection = "bookTitle" }

local function plain(value)
  if type(value) == "table" then value = value[1] end
  if type(value) ~= "string" then return end
  return (value:gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&amp;", "&"))
end

local function to_zotero(csl, doi, arxiv)
  local kind = types[csl.type] or "document"
  local date = {}
  for i, part in ipairs(vim.tbl_get(csl, "issued", "date-parts", 1) or {}) do date[i] = (i == 1 and "%d" or "%02d"):format(part) end
  local item = {
    id = "paper", itemType = kind, title = plain(csl.title), DOI = doi, url = arxiv and "https://arxiv.org/abs/" .. arxiv or "https://doi.org/" .. doi,
    date = table.concat(date, "-"), volume = csl.volume, issue = csl.issue, pages = csl.page, ISBN = plain(csl.ISBN),
    creators = {}, tags = {}, attachments = {},
  }
  if csl.abstract then item.abstractNote = vim.trim((plain(csl.abstract):gsub("<[^>]+>", ""))) end
  if venue[kind] then item[venue[kind]] = plain(csl["container-title"]) end
  if kind == "preprint" then item.repository = csl.publisher else item.publisher = csl.publisher end
  if arxiv then item.archiveID = "arXiv:" .. arxiv end
  for _, role in ipairs({ "author", "editor" }) do
    for _, who in ipairs(csl[role] or {}) do
      table.insert(item.creators, who.family and { creatorType = role, firstName = who.given or "", lastName = who.family }
        or { creatorType = role, lastName = who.literal or who.name, fieldMode = 1 })
    end
  end
  return item
end

local function identify(text)
  text = vim.trim(text):gsub("%%2[Ff]", "/")
  local arxiv = text:match("arxiv%.org/%a+/(%d%d%d%d%.%d%d%d%d%d?)") or text:match("^[aA]r[xX]iv:%s*(%d%d%d%d%.%d%d%d%d%d?)")
    or text:match("10%.48550/[aA][rR][xX][iI][vV]%.(%d%d%d%d%.%d%d%d%d%d?)") or text:match("^(%d%d%d%d%.%d%d%d%d%d?)v?%d*$")
  if arxiv then return "10.48550/arXiv." .. arxiv, arxiv end
  local doi = text:match("10%.%d%d%d%d+/[^%s?#]+")
  return doi and doi:gsub("[.,;]+$", "") or nil
end

local function lookup(words)
  local code, body = curl("-G", "--data-urlencode", "query.bibliographic=" .. words,
    "https://api.crossref.org/works?rows=12&select=DOI,title,author,issued,container-title")
  if code ~= 200 then return say("Crossref search failed.", vim.log.levels.WARN) end
  local hit = choose(vim.json.decode(body).message.items, {
    prompt = "Which paper?",
    format_item = function(item)
      local who = vim.tbl_get(item, "author", 1, "family") or "?"
      local year = vim.tbl_get(item, "issued", "date-parts", 1, 1)
      return ("%s %s  %s  · %s"):format(who, type(year) == "number" and year or "n.d.", plain(item.title) or "", plain(item["container-title"]) or "")
    end,
  })
  return hit and hit.DOI
end

local function add()
  local clip = vim.fn.getreg("+")
  local text = wait(function(done)
    vim.ui.input({ prompt = "DOI, arXiv, URL or title: ", default = #clip < 300 and identify(clip) and vim.trim(clip) or "" }, done)
  end)
  if not text or text == "" then return end
  local doi, arxiv = identify(text)
  doi = doi or lookup(text)
  if not doi then return end

  local known = ask("find", doi)
  if not known then return end
  if known.mine then
    say("Already in your collection.")
    return require("phd_zotcite.papers").open(known.key)
  end
  if known.key and choose({ "Cancel", "Add a copy" }, {
    prompt = "The lab library already has this as @" .. known.key .. ". Drag it into your collection in Zotero to avoid a duplicate.",
  }) ~= "Add a copy" then return end

  local code, body = curl("-H", "Accept: application/vnd.citationstyles.csl+json", "https://doi.org/" .. doi)
  if code ~= 200 then return say("No metadata found for " .. doi, vim.log.levels.WARN) end
  local item = to_zotero(vim.json.decode(body, { luanil = { object = true, array = true } }), doi, arxiv)

  -- An empty session selects the collection, so the real save goes straight there.
  local session = ("%d"):format(vim.uv.hrtime())
  code = post("saveItems", { sessionID = session .. "s", items = {} })
  if code ~= 201 then return say("Zotero isn't answering. Is it open?", vim.log.levels.WARN) end
  post("updateSession", { sessionID = session .. "s", target = "C" .. known.target })
  local _, selected = post("getSelectedCollection", vim.empty_dict())
  if tostring(vim.json.decode(selected).id) ~= known.target then
    return say("Couldn't select your collection in Zotero. Nothing was added.", vim.log.levels.WARN)
  end
  code = post("saveItems", { sessionID = session, uri = item.url, items = { item } })
  if code ~= 201 then return say("Zotero couldn't save the paper.", vim.log.levels.WARN) end
  say("Added " .. item.title .. ". Fetching the PDF…")

  if arxiv then
    local url, file = "https://arxiv.org/pdf/" .. arxiv, vim.fn.tempname() .. ".pdf"
    code = curl("-o", file, url)
    if code == 200 then
      code = curl("-H", "Content-Type: application/pdf", "--data-binary", "@" .. file,
        "-H", "X-Metadata: " .. vim.json.encode({ sessionID = session, parentItemID = "paper", title = "Full Text PDF", url = url }),
        zotero .. "saveAttachment")
    end
  else
    code = post("saveAttachmentFromResolver", { sessionID = session, itemID = "paper" })
  end
  if code ~= 201 then say("No open PDF found. Save it from your browser and attach it in Zotero.", vim.log.levels.WARN) end

  for _ = 1, 10 do
    local found = ask("find", doi)
    if found and found.mine then return require("phd_zotcite.papers").open(found.key) end
    wait(function(done) vim.defer_fn(done, 1000) end)
  end
  say("Added, but Better BibTeX hasn't given it a key yet. Find it with Space z p.", vim.log.levels.WARN)
end

return function() coroutine.wrap(add)() end
