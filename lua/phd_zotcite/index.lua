-- Headless helper. Only the Zotcite data module runs here. No editing hooks,
-- LSP server or automatic bibliography writes are installed in the editor.
vim.opt.runtimepath:prepend(arg[1])
local config = require("zotcite.config")
local opts = config.get_config()
opts.key_type = "better-bibtex"
opts.zotero_sqlite_path = vim.fn.expand("~/Zotero/zotero.sqlite")
opts.tmpdir = vim.fn.stdpath("cache") .. "/phd-zotcite"
vim.fn.mkdir(opts.tmpdir, "p", 448)
-- Zotcite normally resolves this per document from its filetype plugin.
config.get_key_type = function() return opts.key_type end
-- Clone the 1 GB library instead of copying it: instant, and no extra disk.
vim.uv.fs_copyfile = function(from, to)
  return vim.system({ "cp", "-c", from, to }):wait().code == 0
end
local zot = require("zotcite.zotero")
assert(zot.init(), "Zotcite could not load the Zotero library")

-- WSciML / Members / Krebsbach. Search covers it and its subcollections.
-- Citations already in notes still resolve against the whole library.
local group, collection = 269602, "7USLA5Z5"
local target
local function scope()
  local sql = ("WITH RECURSIVE t(id) AS (SELECT collectionID FROM collections JOIN groups USING(libraryID)"
    .. " WHERE groupID=%d AND key='%s' UNION SELECT c.collectionID FROM collections c JOIN t ON c.parentCollectionID=t.id)"
    .. " SELECT t.id, coalesce(items.key,'') FROM t LEFT JOIN collectionItems ON collectionID=t.id LEFT JOIN items USING(itemID)"):format(group, collection)
  local result = vim.system({ "sqlite3", "-readonly", opts.tmpdir .. "/copy_of_zotero.sqlite", sql }, { text = true }):wait()
  assert(result.code == 0 and result.stdout ~= "", "Cannot find the Krebsbach collection in Zotero")
  local mine = {}
  target = result.stdout:match("^%d+")
  for key in result.stdout:gmatch("|(%w+)") do mine[key] = true end
  return mine
end

local keys, records, generation = {}, {}, nil
local function refresh()
  local db = opts.zotero_sqlite_path
  local stamp = math.max(vim.fn.getftime(db), vim.fn.getftime(db .. "-wal"), vim.fn.getftime(db .. "-shm"))
  if generation == stamp then return end
  local refs = zot.get_match("", "")
  local mine = scope()
  keys, records = {}, {}
  for _, ref in ipairs(refs) do
    -- Ignore Zotcite's temporary fallback guesses for items without BBT keys.
    local key = ref.citationKey
    ref.rich = ref.rich or (ref.title:gsub("%s+:", ":"))
    ref.title = ref.rich:gsub("</?%a+>", "")
    if key and key:match("^[%w][%w._%-]*$") and #key <= 240 then
      local id = key:lower()
      if keys[id] == nil then keys[id] = ref else keys[id] = false end
    end
  end
  -- Normalize once. Zotcite returns author surnames as a comma-separated
  -- string, including coauthors who aren't part of the citation key.
  for id, ref in pairs(keys) do
    if ref and mine[ref.zotkey] then
      ref.mine = true
      records[#records + 1] = { id, ref.alastnm:lower(), ref.title:lower(), ref }
    end
  end
  table.sort(records, function(a, b) return a[1] < b[1] end)
  generation = stamp
end

local function search(query)
  query = query:lower()
  local buckets = { {}, {}, {}, {} }
  for _, record in ipairs(records) do
    local pos = record[1]:find(query, 1, true)
    local rank = pos == 1 and 1 or (pos and 2)
      or (record[2]:find(query, 1, true) and 3)
      or (record[3]:find(query, 1, true) and 4)
    if rank and #buckets[rank] < 60 then
      table.insert(buckets[rank], record[4])
      if #buckets[1] == 60 then break end
    end
  end
  local rows = {}
  for _, bucket in ipairs(buckets) do
    for _, ref in ipairs(bucket) do
      rows[#rows + 1] = { ref.citationKey, ref.title, ref.alastnm, ref.year }
      if #rows == 60 then return rows end
    end
  end
  return rows
end

-- Zotcite's built-in open_in_zotero link assumes a personal library.
-- Resolve the group in the same local snapshot as the selected attachment.
local function library(ref)
  assert(ref.zotkey:match("^[A-Z0-9]+$"))
  local sql = "SELECT coalesce('groups/' || groupID,'library') FROM items"
    .. " LEFT JOIN groups USING(libraryID) WHERE items.key='" .. ref.zotkey .. "'"
  local result = vim.system({ "sqlite3", "-readonly", opts.tmpdir .. "/copy_of_zotero.sqlite", sql }):wait()
  local path = vim.trim(result.stdout or "")
  assert(result.code == 0 and (path == "library" or path:match("^groups/%d+$")), "Cannot resolve the Zotero library")
  return path .. "/items/"
end

-- Zotero's web reader wants the group's or user's name in the address too.
local function web(ref, attachment)
  local sql = "SELECT CASE WHEN groupID IS NULL THEN (SELECT value FROM settings WHERE setting='account' AND key='username')"
    .. " ELSE 'groups/' || groupID || '/' || name END FROM items LEFT JOIN groups USING(libraryID) WHERE items.key='" .. ref.zotkey .. "'"
  local result = vim.system({ "sqlite3", "-readonly", opts.tmpdir .. "/copy_of_zotero.sqlite", sql }, { text = true }):wait()
  local owner = vim.trim(result.stdout):lower():gsub("[^%w/_-]+", "_")
  return ("https://www.zotero.org/%s/items/%s/attachment/%s/reader"):format(owner, ref.zotkey, attachment)
end

-- Pandoc reads CSL JSON, which keeps Zotero's own <i> and <sub> in titles.
local types = {
  blogPost = "post-weblog", book = "book", bookSection = "chapter", computerProgram = "software",
  conferencePaper = "paper-conference", dataset = "dataset", encyclopediaArticle = "entry-encyclopedia",
  journalArticle = "article-journal", magazineArticle = "article-magazine", manuscript = "manuscript",
  newspaperArticle = "article-newspaper", patent = "patent", preprint = "article",
  presentation = "speech", report = "report", thesis = "thesis", webpage = "webpage",
}
local names = {
  author = { "author", "presenter", "programmer", "inventor" }, editor = { "editor" },
  translator = { "translator" }, ["container-author"] = { "bookAuthor" }, ["collection-editor"] = { "seriesEditor" },
}
local fields = {
  title = { "rich" }, volume = { "volume" }, issue = { "issue" }, page = { "pages" }, edition = { "edition" },
  ["container-title"] = { "publicationTitle", "bookTitle", "proceedingsTitle", "encyclopediaTitle", "websiteTitle", "blogTitle" },
  publisher = { "publisher", "university", "institution", "repository", "company" }, ["publisher-place"] = { "place" },
  ["collection-title"] = { "series" }, ["collection-number"] = { "seriesNumber" }, ["event-title"] = { "conferenceName", "meetingName" },
  genre = { "thesisType", "reportType" }, number = { "reportNumber", "patentNumber", "archiveID" },
  version = { "versionNumber" }, DOI = { "DOI" }, URL = { "url" }, ISBN = { "ISBN" },
}
local function csl(ref)
  local item = { id = ref.citationKey, type = types[ref.etype] or "document" }
  for name, sources in pairs(fields) do
    for _, source in ipairs(sources) do item[name] = item[name] or ref[source] end
  end
  -- Some records hold the DOI as a web address.
  if item.DOI then item.DOI = vim.trim(item.DOI):gsub("^https?://[%w.]*doi%.org/", ""):gsub("^[Dd][Oo][Ii]:%s*", "") end
  for name, sources in pairs(names) do
    for _, source in ipairs(sources) do
      if not item[name] and ref[source] then
        item[name] = vim.tbl_map(function(who)
          local given = who[2] ~= vim.NIL and who[2] ~= "" and who[2]
          return given and { family = who[1], given = given } or { literal = who[1] }
        end, ref[source])
      end
    end
  end
  local date = {}
  for part in (ref.date or ref.issueDate or ""):match("^[%d%-]*"):gmatch("%d+") do
    if tonumber(part) == 0 then break end
    date[#date + 1] = tonumber(part)
  end
  if #date > 0 then item.issued = { ["date-parts"] = { date } } end
  return item
end

local function bibliography(wanted)
  local items, missing = {}, {}
  for key in wanted:gmatch("%S+") do
    local ref = keys[key:lower()]
    if ref and ref.citationKey == key then items[#items + 1] = csl(ref) else missing[#missing + 1] = key end
  end
  return { items = items, missing = missing }
end

-- Author and year for each key, worded as the exported PDF words them.
local function labels(wanted)
  local found = {}
  for key in wanted:gmatch("%S+") do
    local ref = keys[key:lower()]
    if ref and ref.citationKey == key then
      local item = csl(ref)
      local who = {}
      for i, name in ipairs(item.author or item.editor or {}) do who[i] = name.family or name.literal end
      local text = #who > 2 and who[1] .. " et al." or table.concat(who, " and ")
      if text == "" then text = ref.shortTitle or ref.title end
      found[key] = { text, item.issued and tostring(item.issued["date-parts"][1][1]) or "n.d." }
    else
      found[key] = false
    end
  end
  return found
end

local function list()
  return vim.tbl_map(function(record)
    local ref = record[4]
    return {
      key = ref.citationKey, title = ref.title, authors = ref.alastnm, label = labels(ref.citationKey)[ref.citationKey],
      abstract = ref.abstractNote, venue = ref.publicationTitle or ref.proceedingsTitle or ref.repository or ref.publisher,
    }
  end, records)
end

-- A paper already in the library, preferring the Krebsbach copy.
local function find(doi)
  local found
  doi = doi:lower()
  local arxiv = doi:match("^10%.48550/arxiv%.(.+)")
  for _, ref in pairs(keys) do
    if ref and (not found or ref.mine) then
      local same = ref.DOI and vim.trim(ref.DOI):lower():gsub("^https?://[%w.]*doi%.org/", "") == doi
      if same or arxiv and ((ref.url or "") .. " " .. (ref.archiveID or "")):find(arxiv, 1, true) then found = ref end
    end
  end
  return { target = target, key = found and found.citationKey, mine = found and found.mine }
end

local function handle(req)
  refresh()
  if req.action == "list" then return list() end
  if req.action == "find" then return find(req.key) end
  if req.action == "search" then return search(req.key) end
  if req.action == "labels" then return labels(req.key) end
  if req.action == "bibliography" then return bibliography(req.key) end
  local ref = keys[req.key:lower()]
  if ref == false then return nil, "Duplicate citation key. Resolve it in Zotero before using it here." end
  if not ref or req.key ~= ref.citationKey then return nil, "No exact Zotero citation key found." end
  if req.action == "highlights" then
    local lines = zot.get_annotations(ref.zotkey, 0)
    if not lines or #lines == 0 then return nil, "No Zotero highlights on this paper." end
    return lines
  end
  if req.action == "paper" then
    return { title = ref.title, abstract = ref.abstractNote, label = table.concat(labels(req.key)[req.key], " "), uri = "zotero://select/" .. library(ref) .. ref.zotkey }
  end
  local files, err = zot.get_attachment(req.key)
  -- Zotcite calls an empty answer a failed query.
  if not files then return nil, err == "SQL query failed" and "No PDF attachment on this paper." or err end
  local pdfs = {}
  for _, file in ipairs(files) do
    if file.path:lower():match("%.pdf$") then
      local path = file.path:gsub("^storage:", function() return vim.fn.expand("~/Zotero/storage/") .. file.key .. "/" end)
      pdfs[#pdfs + 1] = { name = vim.fs.basename(path), path = path, web = web(ref, file.key) }
    end
  end
  if #pdfs == 0 then return nil, "No PDF attachment on this paper." end
  return pdfs
end

refresh()
for line in io.lines() do
  local req = vim.json.decode(line)
  local ok, data, err = pcall(handle, req)
  if not ok then err, data = tostring(data), nil end
  io.write(vim.json.encode({ id = req.id, data = data, error = err }), "\n")
  io.flush()
end
