-- Neovim 0.12, obsidian.nvim and Snacks. The writing view is specific to "phd".
if vim.g.vscode then return end

-- Keep inherited TeX snippets off the automatic Markdown menu. Ctrl-Space
-- still requests snippets explicitly, and Blink adds Zotcite separately.
local blink = package.loaded["blink.cmp.config"]
if blink and not blink.sources.per_filetype.markdown then
  blink.sources.per_filetype.markdown = function()
    if vim.bo.filetype ~= "markdown" then return { inherit_defaults = true } end
    local defaults = blink.sources.default
    if type(defaults) == "function" then defaults = defaults() end
    return vim.tbl_filter(function(id) return id ~= "snippets" end, defaults)
  end
end

-- This nvim-treesitter expects one node per capture, but Neovim 0.12 passes a
-- list, which breaks every note with a fenced language.
vim.treesitter.query.add_directive("set-lang-from-info-string!", function(match, _, buf, pred, metadata)
  local node = match[pred[2]]
  if type(node) == "table" then node = node[#node] end
  if not node then return end
  local lang = vim.treesitter.get_node_text(node, buf):lower():match("[%w_+-]+") or ""
  metadata["injection.language"] = vim.filetype.match({ filename = "a." .. lang }) or lang
end, { force = true })

-- Positron's colors for R and Python, in notes and in their own files.
local code_colors = {
  dark = {
    plain = "#CCCCCC", text = "#D4D4D4", variable = "#9CDCFE", constant = "#4FC1FF", call = "#DCDCAA", type = "#4EC9B0", string = "#CE9178",
    escape = "#D7BA7D", regexp = "#D16969", number = "#B5CEA8", comment = "#6A9955", keyword = "#569CD6", control = "#C586C0",
    brackets = { "#FFD700", "#DA70D6", "#179FFF" },
  },
  light = {
    plain = "#3B3B3B", text = "#000000", variable = "#001080", constant = "#0070C1", call = "#795E26", type = "#267F99", string = "#A31515",
    escape = "#EE0000", regexp = "#811F3F", number = "#098658", comment = "#008000", keyword = "#0000FF", control = "#AF00DB",
    brackets = { "#0431FA", "#319331", "#7B3814" },
  },
}
local code_groups = {
  plain = "punctuation.delimiter",
  text = "operator",
  variable = "variable variable.parameter variable.member",
  constant = "constant",
  call = "function function.call function.builtin function.method function.method.call attribute attribute.builtin",
  type = "type type.builtin type.definition constructor module module.builtin",
  string = "string string.documentation",
  escape = "string.escape",
  regexp = "string.regexp",
  number = "number number.float",
  comment = "comment keyword.directive",
  keyword = "keyword.function keyword.type keyword.operator keyword.coroutine boolean constant.builtin variable.builtin punctuation.special function.macro",
  control = "keyword keyword.import keyword.conditional keyword.repeat keyword.return keyword.exception",
}
local function color_code(name)
  local c = code_colors[name]
  for _, lang in ipairs({ "r", "python" }) do
    for color, captures in pairs(code_groups) do
      for capture in captures:gmatch("%S+") do vim.api.nvim_set_hl(0, "@" .. capture .. "." .. lang, { fg = c[color] }) end
    end
    for depth, fg in ipairs(c.brackets) do vim.api.nvim_set_hl(0, "@punctuation.bracket." .. depth .. "." .. lang, { fg = fg }) end
  end
end

-- Color brackets by how deeply they are nested.
local bracket = { ["("] = 1, ["["] = 1, ["[["] = 1, ["{"] = 1, [")"] = 0, ["]"] = 0, ["]]"] = 0, ["}"] = 0 }
local depths = {}
local function bracket_depth(node, at)
  local depth, parent = 0, node:parent()
  while parent do
    local kind = parent:type()
    if bracket[parent:child(0):type()] == 1 and kind ~= "interpolation" then
      depth = depth + 1
    elseif kind ~= "interpolation" and kind ~= "program" and kind ~= "module" and kind ~= "block" then
      local open = 0
      for child in parent:iter_children() do
        local _, _, start = child:start()
        if start > at then break end
        local side = bracket[child:type()]
        if side == 1 or (side == 0 and start < at) then open = side end
      end
      depth = depth + open
    end
    parent = parent:parent()
  end
  return (depth - 1) % 3 + 1
end
vim.treesitter.query.add_predicate("bracket-depth?", function(match, _, buf, pred)
  local node = match[pred[2]]
  if type(node) == "table" then node = node[#node] end
  local _, _, at = node:start()
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  if depths.buf ~= buf or depths.tick ~= tick then depths = { buf = buf, tick = tick } end
  depths[at] = depths[at] or bracket_depth(node, at)
  return depths[at] == tonumber(pred[3])
end, { force = true })
for lang, extra in pairs({
  r = [[
    (function_definition name: "function" @keyword)
    (for_statement "in" @operator)
    (dots) @variable
    ["$" "@" ":"] @keyword.operator
    ["::" ":::"] @punctuation.delimiter
    (extract_operator rhs: (identifier) @variable.member)
    (call function: (extract_operator rhs: (identifier) @function.method.call))
  ]],
  python = [[
    (function_definition name: (identifier) @function)
    (parameters (identifier) @variable.parameter)
    (for_statement "in" @keyword.repeat)
    (for_in_clause "in" @keyword.repeat)
    (await "await" @keyword)
    (import_from_statement name: (dotted_name (identifier) @function) (#lua-match? @function "^%l"))
    (import_from_statement name: (aliased_import name: (dotted_name (identifier) @function) alias: (identifier) @function) (#lua-match? @function "^%l"))
  ]],
}) do
  local text = ""
  for _, file in ipairs(vim.treesitter.query.get_files(lang, "highlights")) do
    text = text .. table.concat(vim.fn.readfile(file), "\n") .. "\n"
  end
  local brackets = lang == "r" and '["(" ")" "{" "}" "[" "]" "[[" "]]"]' or '["(" ")" "{" "}" "[" "]"]'
  for depth = 1, 3 do
    extra = extra .. ("(%s @punctuation.bracket.%d (#bracket-depth? @punctuation.bracket.%d %d))\n"):format(brackets, depth, depth, depth)
  end
  vim.treesitter.query.set(lang, "highlights", text .. extra)
end
color_code("dark")

local width, font, spacing = 75, "JetBrainsMono-Medium 15", 1.03
-- Notion's font, for the title and top bar. The terminal needs a monospace.
local inter = vim.fn.expand("~/Library/Fonts/Inter-")
local themes = {
  dark = {
    paper = "#1c1c1c", text = "#dadada", muted = "#b3b3b3", accent = "#b39afa", strong = "#ffffff",
    heading = "#dadada", subheading = "#dadada", link = "#b39afa", underline = "#b39afa", code = "#292929", bullet = "#a0a0a0", visual = "#44375f", cursor = "#ffffff", cursor_text = "#000000",
    stroke = 0.08, menu = "#262626", selection = "#3a3a3a",
  },
  light = {
    paper = "#ffffff", text = "#2c2c2b", muted = "#787774", accent = "#6940a5", strong = "#2c2c2b",
    heading = "#2c2c2b", subheading = "#2c2c2b", link = "#6940a5", underline = "#6940a5", code = "#f1f0ef", bullet = "#787774",
    visual = "#d3e5f2", cursor = "#2c2c2b", cursor_text = "#ffffff",
    stroke = 0.08, menu = "#f9f8f7", selection = "#e9e8e6",
  },
}
-- Just enough LaTeX for math. The full editor rules are slow.
local math_query = [[
  [(inline_formula) (displayed_equation) (math_environment)] @markup.math
  (word) @math.variable
  (letter) @math.variable
  ((word) @math.number (#lua-match? @math.number "^[%d.]+$"))
  ((letter) @math.number (#lua-match? @math.number "^%d$"))
  (text_mode content: (curly_group (text (word) @math.text)))
  (command_name) @math.command
  (text_mode command: _ @math.command)
  (begin command: _ @math.control name: (curly_group_text (text) @math.environment))
  (end command: _ @math.control name: (curly_group_text (text) @math.environment))
  (math_delimiter left_command: _ @math.control right_command: _ @math.control)
  ["$" "$$" "\\(" "\\)" "\\[" "\\]"] @math.delimiter
  ["{" "}"] @math.bracket
]]
local theme
local api = vim.api
local styles = api.nvim_create_namespace("phd.writing")
-- Allow :luafile to replace an open writing view without reloading the note.
if vim.g.phd_writing_loaded and Snacks then
  local old = Snacks.zen.win
  if old and old:valid() and vim.w[old.win].phd_writing then
    old:close()
  end
end
vim.g.phd_writing_loaded = true
local group = api.nvim_create_augroup("PhdWriting", {})
local properties = api.nvim_create_namespace("phd.properties")
local footer = api.nvim_create_namespace("obsidian.footer")
local view, rendered
local enabled = true

local theme_file = vim.fn.stdpath("state") .. "/phd-writing-theme"
theme = themes[vim.fn.filereadable(theme_file) == 1 and vim.fn.readfile(theme_file)[1] or "dark"]

-- The view covers the whole screen, so theme everything while it is open
-- (menus, messages, the color exposed by a resize), then put it all back.
local saved, dayfox
local function set_groups(groups)
  for name, spec in pairs(groups) do
    -- Snacks encodes image ids in these colors.
    if not name:find("^SnacksImage%d") then api.nvim_set_hl(0, name, spec) end
  end
end

local function restore_colors()
  if saved then set_groups(saved) end
  saved = nil
end

local function apply_colors()
  if saved then set_groups(saved) else
    saved = api.nvim_get_hl(0, {})
    for _, spec in pairs(saved) do spec.default = nil end
  end
  local t = theme
  -- Carbonfox is too pale for a light page, so start from its light sibling.
  if t == themes.light then
    if not dayfox then
      dayfox = {}
      for name, g in pairs(require("nightfox.group").load("dayfox")) do
        local spec = { fg = g.fg, bg = g.bg, sp = g.sp, link = g.link }
        for style in (g.style or ""):gmatch("[%w_]+") do
          if style ~= "NONE" then spec[style] = true end
        end
        dayfox[name] = spec
      end
    end
    set_groups(dayfox)
  end
  local function colors(names, spec)
    for name in names:gmatch("%S+") do api.nvim_set_hl(0, name, spec) end
  end
  color_code(t == themes.light and "light" or "dark")
  colors("Normal NormalNC MsgArea MsgSeparator StatusLine StatusLineNC", { fg = t.text, bg = t.paper })
  colors("NormalFloat Pmenu", { fg = t.text, bg = t.menu })
  colors("PmenuSel", { fg = t.text, bg = t.selection })
  colors("PmenuSbar", { bg = t.menu })
  colors("PmenuThumb", { bg = t.selection })
  colors("BlinkCmpLabelDescription BlinkCmpLabelDetail BlinkCmpSource", { fg = t.muted })
  colors("BlinkCmpLabelMatch", { fg = t.accent, bold = true })
  colors("WritingLabel", { fg = t.muted })
  colors("WritingCitation", { fg = t.accent })
  colors("WritingCode", { bg = t.code })
  colors("MoltenVirtualText", { fg = t.muted })
  colors("MoltenCell", {})
  colors("WritingOutlineLink", { fg = t.text })
  colors("WritingOutlineOver", { fg = t.muted, bg = t.menu })
  colors("WritingHeading @markup.heading @markup.strong @markup.strong.markdown_inline", { fg = t.text, bold = true })
  colors("@markup.math @markup.math.latex", { fg = t.strong })
  local c = code_colors[t == themes.light and "light" or "dark"]
  for name, fg in pairs({
    command = c.call, control = c.control, environment = c.type, variable = c.variable,
    number = c.number, text = c.string, delimiter = t.muted,
    bracket = c.brackets[1],
  }) do
    colors("@math." .. name .. ".latex", { fg = fg })
  end
  colors("@markup.raw.markdown_inline", { fg = t.text, bg = t.code })
  colors("ObsidianBullet @markup.list", { fg = t.bullet })
  colors("ObsidianRefText @markup.link.label @markup.link.url", { fg = t.link, sp = t.underline, underline = true })
  colors("ObsidianTag ObsidianExtLinkIcon", { fg = t.accent })
  colors("Visual", { bg = t.visual })
  colors("@property.yaml @punctuation.delimiter.yaml @punctuation.bracket.yaml @punctuation.special.yaml @keyword.directive.markdown", { fg = t.muted })
  colors("@string.yaml @string.special.yaml @number.yaml @boolean.yaml", { fg = t.text })
  for level, fg in ipairs({ t.heading, t.strong, t.subheading, t.muted, t.muted, t.muted }) do
    colors("@markup.heading." .. level .. ".markdown", { fg = fg, bold = true })
  end
end

-- Set properties only in the attached iTerm2 session. Re-select its launch
-- profile on exit, on suspend and when returning to the regular editor.
local profile = vim.env.ITERM_PROFILE
local changed, styled = false, false
local styled_cols, styled_rows
local function can_style_terminal()
  return vim.env.TERM_PROGRAM == "iTerm.app" and not vim.env.TMUX
    and profile and not profile:find("%c") and #api.nvim_list_uis() > 0
end

local function terminal_settings()
  local settings = {
    ["Scrollback in Alternate Screen"] = false,
    ["Normal Font"] = font, ["Vertical Spacing"] = spacing,
    ["Use Non-ASCII Font"] = true, ["Non Ascii Font"] = "MesloLGLDZNFM-Regular 13",
    -- Send Cmd+Enter and Cmd+Shift+Enter to Neovim, not iTerm's full screen.
    ["Keyboard Map"] = {
      ["0xd-0x100000"] = { Action = 10, Text = "[13;9u" }, ["0xd-0x120000"] = { Action = 10, Text = "[13;10u" },
    },
  }
  for key, hex in pairs({ Background = theme.paper, Cursor = theme.cursor, ["Cursor Text"] = theme.cursor_text }) do
    local color = { ["Color Space"] = "sRGB", ["Alpha Component"] = 1 }
    for i, name in ipairs({ "Red", "Green", "Blue" }) do
      color[name .. " Component"] = tonumber(hex:sub(i * 2, i * 2 + 1), 16) / 255
    end
    settings[key .. " Color (Dark)"], settings[key .. " Color (Light)"] = color, color
  end
  return settings
end

local function profile_command(settings)
  local fields = {}
  for key, value in pairs(settings) do
    table.insert(fields, key .. "=" .. vim.base64.encode(vim.json.encode(value)))
  end
  return "SetProfileProperty=" .. table.concat(fields, ";")
end

-- Call the tab "vault" once a vault file is open. The profile blocks renaming,
-- so allow it for this session. Restoring the profile restores the title.
local named = false
local function name_tab()
  if not can_style_terminal() then return end
  local root = tostring(Obsidian.workspace.root)
  if not named and not vim.startswith(api.nvim_buf_get_name(0), root .. "/") and not vim.startswith(vim.fn.getcwd() .. "/", root .. "/") then return end
  named = true
  api.nvim_ui_send("\027]1337;" .. profile_command({ ["Allow Title Setting"] = true, ["Title Components"] = 1 }) .. "\007\027]0;vault\007")
end

local function terminal(on, leaving)
  if not can_style_terminal() or (changed == on and not (leaving and (styled or named))) then return end
  -- Neovim answers a terminal color change by resetting 'background', which
  -- drops the colorscheme and every image. This view manages both itself.
  if on then
    for _, au in ipairs(api.nvim_get_autocmds({ group = "nvim.tty", event = "TermResponse" })) do
      if (au.desc or ""):find("'background'", 1, true) then api.nvim_del_autocmd(au.id) end
    end
  end
  local function send(command) api.nvim_ui_send("\027]1337;" .. command .. "\007") end
  if on then
    send(profile_command(terminal_settings()))
  else
    -- Cover the note, so it never shows in the wrong font.
    local blank = leaving and changed and api.nvim_open_win(api.nvim_create_buf(false, true), false, {
      relative = "editor", row = 0, col = 0, width = 999, height = 999, zindex = 1000,
      style = "minimal", border = "none", focusable = false, noautocmd = true,
    })
    if blank then
      vim.wo[blank].winhighlight = "NormalFloat:Normal,EndOfBuffer:Normal"
      api.nvim__redraw({ flush = true })
    end
    -- By default iTerm copies the screen into the shell history whenever
    -- Neovim clears it, so keep that off until Neovim is gone.
    send("SetProfile=" .. profile)
    send(profile_command({ ["Scrollback in Alternate Screen"] = false }))
    if leaving then
      -- Let iTerm finish resizing, or the shell draws its prompt too narrow.
      local cols, rows = vim.o.columns, vim.o.lines
      if changed and (cols ~= styled_cols or rows ~= styled_rows) then
        api.nvim__redraw({ flush = true })
        vim.wait(400, function() return vim.o.columns ~= cols or vim.o.lines ~= rows end, 5)
      end
      if blank and vim.v.exiting == vim.NIL then api.nvim_win_close(blank, true) end
      api.nvim_ui_send("\027[0m\027[2J\027[H")
      send("SetProfile=" .. profile)
    end
  end
  if not leaving then name_tab() end
  styled = not leaving
  styled_cols, styled_rows = vim.o.columns, vim.o.lines
  changed = on
end

local function note()
  return vim.bo.filetype == "markdown" and vim.b.obsidian_buffer
    and Obsidian and Obsidian.workspace.name == "phd"
end

local function inline_terminal()
  return vim.env.TERM_PROGRAM == "iTerm.app" and not vim.env.TMUX
    and vim.env.SNACKS_GHOSTTY == "true" and #api.nvim_list_uis() > 0
end

-- Standalone display math gets its own centered block.
local function display_math(p)
  local r = p.opts.range
  if not (p.opts.inline and p.opts.type == "math" and r) then return false end
  local lines = api.nvim_buf_get_lines(p.buf, r[1] - 1, r[3], false)
  if not lines[1] or lines[1]:sub(1, r[2]):find("%S") or lines[#lines]:sub(r[4] + 1):find("%S") then
    return false
  end
  local opening = lines[1]:sub(r[2] + 1, r[2] + 2)
  return opening == "$$" or opening == "\\["
end

-- A screen clear makes iTerm free images that aren't placed, but Snacks still
-- counts them as sent. Send the file path again when one comes back.
local sent_images = setmetatable({}, { __mode = "k" })
local held, deletes = false, {}
local function resend_images()
  local image = Snacks.image.image
  if image.phd_resend then return end
  image.phd_resend = true
  -- A frozen screen still loses deleted images, so delete them afterwards,
  -- unless they are back in use by then.
  local terminal = Snacks.image.terminal
  local request = terminal.request
  terminal.request = function(opts)
    if held and opts.a == "d" then
      deletes[opts.i] = opts
      return
    end
    if opts.i then deletes[opts.i] = nil end
    request(opts)
  end
  local del = image.del
  image.del = function(self, ...)
    del(self, ...)
    if not next(self.placements) then self.sent = false end
  end
  -- Sending again can happen while a placement is still being created.
  local update = Snacks.image.placement.update
  Snacks.image.placement.update = function(self)
    if self.opts then return update(self) end
  end
  -- Snacks places an image a moment after sending it. A clear in between would
  -- free it, so place it at once.
  local send = image.send
  image.send = function(self)
    send(self)
    sent_images[self] = true
    for _, p in pairs(self.placements) do Snacks.image.placement.update(p) end
  end
end

-- iTerm's graphics support is explicitly enabled in this configuration.
-- Start Snacks' normal terminal probe asynchronously, but don't wait for
-- its timeout to attach the inline renderer. Other terminals use Snacks.
local sessions = setmetatable({}, { __mode = "v" })
local redrawn = function() end
local fenced_rows, draw_bar, reflow
-- iTerm can lose images when the window is tiled beside a PDF, or be measured
-- halfway through. Measure again and send them all once it stops.
local resent = assert(vim.uv.new_timer())
local function restore_images()
  resent:start(held and 60 or 250, 0, vim.schedule_wrap(function()
    if not view or not inline_terminal() then return end
    api.nvim_exec_autocmds("VimResized", { group = "snacks.image.terminal" })
    for image in pairs(sent_images) do
      if image.sent and next(image.placements) then
        for _, p in pairs(image.placements) do p._state = nil end
        image.sent = false
        image:send()
      end
    end
    draw_bar()
    reflow(true)
  end))
end

local function prepare_images(buf)
  if vim.b[buf].snacks_image_attached or not inline_terminal() then return end
  local image = Snacks.image
  if image.config.enabled == false or not image.config.doc.enabled or not image.config.doc.inline then return end
  image.terminal.detect(function() end)
  if not image.terminal.env().placeholders then return end
  -- Keep this override local to the vault buffer and leave existing queries alone.
  local hl = vim.treesitter.highlighter.active[buf]
  local queries = hl and hl._queries
  local factory = queries and queries.markdown and getmetatable(queries.markdown)
  if factory and factory.new and not queries.latex then
    local ok, query = pcall(factory.new, "latex", math_query)
    if ok then queries.latex = query end
  end
  local session = image.inline.new(buf)
  sessions[buf] = session
  vim.b[buf].snacks_image_attached = true

  -- Scan the writing window once, excluding the duplicate window under Zen.
  -- A small overlap lets the next wheel steps use already placed images.
  local normal_update = session.update
  local generation = 0
  function session:update()
    local win = view
    if not api.nvim_buf_is_loaded(buf) then return end
    if not win or win.buf ~= buf or not win:valid() then
      self.span = nil
      if #vim.fn.win_findbuf(buf) > 0 then return normal_update(self) end
      return
    end
    local info = vim.fn.getwininfo(win.win)[1]
    local top, bottom = info.topline, info.botline
    local tick, cols = api.nvim_buf_get_changedtick(buf), info.width
    local span = self.span
    local scroll = span and span.tick == tick and span.cols == cols and span.height == info.height
    if scroll and top >= span.first + 4 and bottom <= span.last - 4 then return end
    local first, last = top - 10, bottom + 10
    local from, to = first, last
    if scroll and first <= span.last and last >= span.first then
      -- Include the boundary row for injected Markdown and TeX trees.
      if first >= span.first then from = span.last - 1
      elseif last <= span.last then to = span.first + 1 end
    end
    generation = generation + 1
    local request = generation
    local function place(matches)
      if request ~= generation or view ~= win or win.buf ~= buf or not win:valid()
        or api.nvim_buf_get_changedtick(buf) ~= tick then return end
      self.span = { tick = tick, cols = cols, height = info.height, first = first, last = last }
      -- Repeated expressions share the same PNG. Match by position too,
      -- so identical equations don't trade places after a prose edit.
      local old, keep = {}, {}
      for _, p in pairs(self.imgs) do
        old[table.concat(p.opts.pos, ":")] = p
        local r = p.opts.range
        if scroll and r[3] >= first and r[1] <= last then keep[p.id] = p end
      end
      for _, m in ipairs(matches) do
        local p = old[table.concat(m.pos, ":")]
        if not p or p.img.src ~= m.src or not vim.deep_equal(p.opts.range, m.range) then
          if p then keep[p.id] = nil end
          local conceal = image.config.doc.conceal
          if type(conceal) == "function" then conceal = conceal(m.lang, m.type) end
          p = image.placement.new(buf, m.src, Snacks.config.merge({}, image.config.doc, {
            pos = m.pos, range = m.range, inline = true, type = m.type,
            conceal = vim.b[buf].snacks_image_conceal or conceal,
            on_update = function(item)
              for _, id in ipairs(item.eids) do self.idx[id] = item end
            end,
          }))
        end
        keep[p.id] = p
        -- Deleting a line and undoing it drops the marks, not the image.
        local mark = p.eids[1] and api.nvim_buf_get_extmark_by_id(buf, image.placement.ns, p.eids[1], { details = true })
        if mark and (not mark[1] or mark[3].invalid) then p._state = nil end
        -- Place cached visible images in this frame. Offscreen placements
        -- can use Snacks' ordinary scheduled update.
        if (not scroll or (m.range[1] <= bottom and m.range[3] >= top)) and p:ready() then
          image.placement.update(p)
        end
      end
      self.idx = {}
      for id, p in pairs(self.imgs) do if not keep[id] then p:close() end end
      self.imgs = keep
      for _, p in pairs(keep) do
        for _, id in ipairs(p.eids) do self.idx[id] = p end
      end
      if api.nvim_get_current_win() == win.win then self:conceal() end
    end
    from, to = math.max(1, from), math.min(to, api.nvim_buf_line_count(buf))
    if from > to then return place({}) end
    image.doc.find(buf, place, { from = from, to = to })
  end
end

-- Snacks bakes the global math highlight into the TeX source. Keep the
-- existing math helper's delimiters, sizing and cursor behavior, and give
-- these renders a separate cache key and conversion recipe.
-- Commands the mt and df snippets insert.
local macros = [[
\providecommand{\mat}[1]{\mathbf{#1}}
\providecommand{\diff}{\:\mathrm{d}}
]]

local function writing_math(win)
  local transforms = Snacks.image.doc.transforms
  local latex = transforms.latex
  -- Draw at four times the screen's pixels, shrink once, and fill whole cells,
  -- so the terminal never has to scale an equation.
  local function pixels(inline)
    return function()
      local cell = Snacks.image.terminal.size()
      local w, h, dpi = cell.cell_width, cell.cell_height, 96 * cell.scale
      local args = {
        "-density", dpi * 4, "{src}[{page}]", "-trim", "+repage",
        -- Clear the #161616 sizing rule (including its antialiased edges)
        -- from utils.snacks_math after trimming, preserving the baseline.
        "-channel", "A", "-fx", "r==22/255 && g==r && b==r ? 0 : a", "+channel", "-filter", "Box",
      }
      vim.list_extend(args, inline and { "-resize", ("x%d"):format(h) } or { "-resize", "27%" })
      return vim.list_extend(args, {
        "-background", "none", "-gravity", inline and "West" or "Center",
        "-extent", ("%%[fx:ceil(w/%f)*%f]x%%[fx:ceil(h/%f)*%f]"):format(w, w, h, h),
        -- A little over, or Snacks rounds up to an extra row.
        "-units", "PixelsPerInch", "-density", dpi + 0.5, "-depth", "8",
      })
    end
  end
  Snacks.image.config.convert.magick.phdmath = pixels(false)
  Snacks.image.config.convert.magick.phdinline = pixels(true)
  local cache = {}
  local function render(img, ctx)
    if ctx.buf ~= win.buf or img.ext ~= "math.tex" or not img.content then return latex(img, ctx) end
    local input, tick = img.content, api.nvim_buf_get_changedtick(ctx.buf)
    local cell = Snacks.image.terminal.size()
    local size = cell.cell_width .. "x" .. cell.cell_height
    if cache.buf ~= ctx.buf or cache.tick ~= tick or cache.theme ~= theme or cache.size ~= size then
      cache = { buf = ctx.buf, tick = tick, theme = theme, size = size, tex = {} }
    end
    local inline = not input:find("^%s*%$%$") and not input:find("^%s*\\%[")
    local ext = inline and "phdinline.tex" or "phdmath.tex"
    if cache.tex[input] then
      img.ext, img.content = ext, cache.tex[input]
      return
    end
    latex(img, ctx)
    img.ext = ext
    img.content = img.content:gsub("(\\selectfont%s*\\color%[HTML%]){%x+}", "%1{" .. theme.strong:sub(2) .. "}"
      -- Outline the glyphs: Computer Modern is thin next to the body font.
      .. "\\special{pdf:literal direct 2 Tr " .. theme.stroke .. " w}", 1)
    if inline then
      -- A shorter strut makes inline math match the text's x-height.
      img.content = img.content:gsub("\\rule%[%-5pt%]{0%.4pt}{17pt}}", "\\rule[-3.5pt]{0.4pt}{13.5pt}}\\textstyle ", 1)
    end
    if input:find("\\mat%A") or input:find("\\diff%A") then
      img.content = img.content:gsub("\\begin{document}", function(begin) return macros .. begin end, 1)
    end
    -- Snacks names the image after its source, so note the size there.
    img.content = img.content .. "\n% " .. size
    cache.tex[input] = img.content
  end

  -- Include the offset in Snacks' cached state so a resize can move the
  -- image even when the image itself still fits at its original size.
  local placement = Snacks.image.placement
  local state, draw = placement.state, placement._render

  -- Neovim wraps by the source text, so draw an inline equation over its own
  -- source and hide only the rest. Snacks would count the image as well.
  -- Returns the blanks needed to move one that crosses the margin down a line,
  -- and their column: before the previous character, or they'd cover the image.
  local function inline_pad(p, width, cols)
    local r = p.opts.range
    if p.pad_id then
      api.nvim_buf_del_extmark(p.buf, placement.ns, p.pad_id)
      p.pad_id, p._state = nil, nil
    end
    local first = vim.fn.virtcol({ r[1], r[2] + 1 }, 1, win.win)[1] - 1
    local last = vim.fn.virtcol({ r[1], r[2] + width }, 1, win.win)[1] - 1
    local start = first % cols
    if start == 0 or math.floor(first / cols) == math.floor(last / cols) then return 0 end
    local before = api.nvim_buf_get_lines(p.buf, r[1] - 1, r[1], false)[1]:sub(1, r[2])
    local prev = vim.fn.strcharpart(before, vim.fn.strchars(before) - 1)
    local moved = prev:find("%s") and 0 or vim.fn.strdisplaywidth(prev)
    return cols - start + moved, r[2] - #prev
  end

  local function centered_state(p)
    local s = state(p)
    if p.buf ~= win.buf or not win:valid() then return s end
    local cols = api.nvim_win_get_width(win.win)
    if display_math(p) then
      s.math_left = math.max(0, math.floor((cols - s.loc.width) / 2))
    elseif p.opts.type == "math" and s.loc.height <= 2 and p.img.info and p.opts.range[1] == p.opts.range[3] then
      -- Snacks halves the width of equations just over one row, shrinking them.
      local size, cell = p.img.info.size, Snacks.image.terminal.size()
      s.loc.height = 1
      s.loc.width = math.min(cols, math.ceil(size.width / size.height * cell.cell_height / cell.cell_width - 0.01))
      if s.loc.width <= p.opts.range[4] - p.opts.range[2] then s.pad, s.pad_col = inline_pad(p, s.loc.width, cols) end
    end
    return s
  end
  local function centered_draw(p, marks)
    local left, pad = p._state and p._state.math_left, p._state and p._state.pad
    if pad then
      local image = marks[1]
      image.conceal, image.virt_text_pos = nil, "overlay"
      if image.col + p._state.loc.width < image.end_col then
        marks[2] = {
          row = image.row, col = image.col + p._state.loc.width,
          end_row = image.end_row, end_col = image.end_col, conceal = "", invalidate = true,
        }
      end
      if pad > 0 then
        table.insert(marks, { row = image.row, col = p._state.pad_col, virt_text = { { string.rep(" ", pad) } }, virt_text_pos = "inline" })
      end
      draw(p, marks)
      p.pad_id = pad > 0 and p.eids[#p.eids] or nil
      return redrawn()
    end
    if left then
      -- Snacks overlays source rows and puts any excess image rows on
      -- virtual lines. Both parts of the grid need the same left edge.
      local padding = string.rep(" ", left)
      local r, image = p.opts.range, marks[#marks]
      if not p.hidden and r[3] > r[1] and #marks == 1 and image.virt_lines and image.row == r[1] - 1 then
        -- Snacks draws below source that wraps, but its hidden lines still
        -- take up rows. Draw over the first and fold the others.
        local first = table.remove(image.virt_lines, 1)
        image.virt_text = { first[#first] }
        if #image.virt_lines == 0 then image.virt_lines = nil end
        table.insert(marks, { row = r[1], col = 0, end_row = r[3] - 1, end_col = 0, conceal_lines = "" })
      end
      for _, mark in ipairs(marks) do
        -- Snacks clears text concealment while editing, but also folds
        -- source lines beyond the image height, including the closing $$.
        if p.hidden then
          mark.conceal_lines = nil
          -- Snacks keeps the image's rows as blanks. Don't leave them inside
          -- the source, where they land when it wraps.
          if mark.row + 1 < p.opts.range[3] then mark.virt_lines = nil end
        end
        if mark.virt_text then
          mark.virt_text_pos, mark.virt_text_win_col = "overlay", left
        end
        for i, line in ipairs(mark.virt_lines or {}) do
          mark.virt_lines[i] = { { padding }, line[#line] }
        end
      end
    end
    draw(p, marks)
    redrawn()
  end

  -- The underlying window never leaves the buffer. Refresh only its Snacks
  -- images on a toggle so the new colors appear without a scroll.
  local function refresh()
    if sessions[win.buf] then
      sessions[win.buf].span = nil
      if view == win then return sessions[win.buf]:update() end
    end
    local inline = "snacks.image.inline." .. win.buf
    if api.nvim_buf_is_valid(win.buf) and vim.fn.exists("#" .. inline .. "#BufWinEnter") == 1 then
      api.nvim_exec_autocmds("BufWinEnter", { group = inline, buffer = win.buf, modeline = false })
    end
  end
  transforms.latex = render
  placement.state, placement._render = centered_state, centered_draw
  if not sessions[win.buf] then refresh() end
  win:on("VimResized", function() if not sessions[win.buf] then refresh() end end)
  return function()
    if transforms.latex == render then transforms.latex = latex end
    if placement.state == centered_state then placement.state = state end
    if placement._render == centered_draw then placement._render = draw end
    refresh()
  end, refresh
end

-- Hide Markdown marks on the cursor line except while typing. Code fences and
-- properties are whole hidden lines, so those still show under the cursor.
require("utils.snacks_math").marks = function(row)
  if not view or api.nvim_get_current_win() ~= view.win then return end
  local lines = api.nvim_buf_get_lines(0, 0, row, false)
  if lines[row]:match("^%s*```") or lines[row]:match("^%s*~~~") then return end
  if lines[1] == "---" and not vim.list_contains(vim.list_slice(lines, 2, row - 1), "---") then return end
  return "nc"
end

-- Hide heading markers.
local headings = api.nvim_create_namespace("phd.headings")
api.nvim_set_decoration_provider(headings, {
  on_win = function(_, win) return view ~= nil and win == view.win end,
  on_line = function(_, _, buf, row)
    local line = api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
    -- Shade code, and keep its fences quiet.
    if fenced_rows(buf)[row + 1] then
      api.nvim_buf_set_extmark(buf, headings, row, 0, {
        end_row = row + 1, hl_group = "WritingCode", hl_eol = true, priority = 50, ephemeral = true,
      })
      if line:find("^%s*```") or line:find("^%s*~~~") then
        api.nvim_buf_set_extmark(buf, headings, row, 0, { end_col = #line, hl_group = "WritingLabel", priority = 200, ephemeral = true })
      end
      return
    end
    local indent, marker = line:match("^( *)(#+%s+)%S")
    if not marker then return end
    local node = vim.treesitter.get_node({ bufnr = buf, pos = { row, #indent }, lang = "markdown" })
    if not node or not node:type():find("^atx_h%d_marker$") then return end
    api.nvim_buf_set_extmark(buf, headings, row, 0, {
      end_col = #indent + #marker, conceal = "", ephemeral = true,
    })
  end,
})

-- Neovim hides code fences. Show them in vault notes only.
local function show_fences(buf)
  local hl = vim.treesitter.highlighter.active[buf]
  if not hl then return end
  local text = ""
  for _, file in ipairs(vim.treesitter.query.get_files("markdown", "highlights")) do
    text = text .. table.concat(vim.fn.readfile(file), "\n") .. "\n"
  end
  text = text:gsub('%(#set! conceal ""%)%s*%(#set! conceal_lines ""%)', "")
  hl._queries.markdown = getmetatable(hl:get_query("markdown")).new("markdown", text)
  -- Nothing hides whole lines now, so skip checking each one after every edit.
  hl._conceal_line = nil
end

local function clear_properties()
  if rendered and api.nvim_buf_is_valid(rendered.buf) then
    api.nvim_buf_clear_namespace(rendered.buf, properties, 0, -1)
  end
  rendered = nil
end

-- Values for the top bar. Skip an id or alias that only repeats the title.
local function read_properties(lines, last)
  local name = vim.fn.fnamemodify(api.nvim_buf_get_name(view.buf), ":t:r")
  local fields, key = {}, nil
  local function add(value)
    value = vim.trim(value):gsub("^[\"'](.*)[\"']$", "%1")
    if not key or value == "" or value == "[]" then return end
    if key == "author" or ((key == "id" or key == "aliases" or key == "title") and value == name) then return end
    local bare = key == "id" or key == "aliases" or key == "course" or key == "date"
    table.insert(fields, key == "tags" and "#" .. value or bare and value or key .. " " .. value)
  end
  for i = 2, last - 1 do
    local item = lines[i]:match("^%s*%-%s+(.*)$")
    if item then add(item) else
      local new_key, value = lines[i]:match("^([%w_%-]+):%s*(.*)$")
      key = new_key
      if value then
        local list = value:match("^%[(.*)%]$")
        for _, v in ipairs(list and vim.split(list, ",") or { value }) do add(v) end
      end
    end
  end
  return fields
end

-- The top bar is smaller than the note, so draw its text as one-row images.
local labels = {}
local function clear_label(side)
  local image = labels[side] and (labels[side].image or labels[side].previous)
  if image then image:close() end
  labels[side] = nil
end

local function draw_label(side, chunks)
  local buf, cols = view.backdrop.buf, vim.o.columns
  local id = side == "left" and 3 or 4
  local function text()
    local used = 0
    for _, chunk in ipairs(chunks) do used = used + vim.fn.strdisplaywidth(chunk[1]) end
    api.nvim_buf_set_extmark(buf, styles, 0, 0, {
      id = id, virt_text = chunks, virt_text_win_col = side == "left" and 2 or math.max(0, cols - 2 - used),
    })
  end
  if not inline_terminal() or vim.fn.executable("magick") ~= 1 then return text() end
  if chunks[1][1] == "" then return clear_label(side) end

  local cell = Snacks.image.terminal.size()
  local w, h = cell.cell_width * 2, cell.cell_height * 2
  local args = { "magick", "-background", theme.paper, "-font", inter .. "Regular.ttf", "-pointsize", ("%.1f"):format(14 * w / 9.6) }
  for _, chunk in ipairs(chunks) do
    local label = chunk[1]:gsub("\\", "\\\\"):gsub("%%", "%%%%"):gsub("^@", "\\@")
    vim.list_extend(args, { "-fill", chunk[2] == "Normal" and theme.text or theme.muted, "label:" .. label })
  end
  vim.list_extend(args, {
    "+append", "-gravity", side == "left" and "West" or "East",
    "-extent", ("%%[fx:round(ceil(w/%f)*%f)]x%d"):format(w, w, math.floor(h + 0.5)), "-depth", "8",
  })
  local key = table.concat(args, "\n")
  local old = labels[side]
  if old and old.key == key and old.buf == buf then
    if old.image and old.cols ~= cols then
      old.cols, old.image._state = cols, nil
      Snacks.image.placement.update(old.image)
    end
    return
  end

  local cache = vim.fn.stdpath("cache") .. "/phd-writing"
  local file = cache .. "/" .. vim.fn.sha256("label" .. key) .. ".png"
  local current = { key = key, buf = buf, cols = cols, previous = old and (old.image or old.previous) }
  labels[side] = current
  local function place()
    if labels[side] ~= current or not api.nvim_buf_is_valid(buf) then return end
    local cells = math.floor(Snacks.image.util.dim(file).width / w + 0.5)
    local image = Snacks.image.placement.new(buf, file, { inline = true, pos = { 1, 0 } })
    image.state = function(self)
      local s = Snacks.image.placement.state(self)
      s.loc.width, s.loc.height = cells, 1
      return s
    end
    image._render = function(self, marks)
      marks[1].virt_text_pos = "overlay"
      marks[1].virt_text_win_col = side == "left" and 2 or math.max(0, current.cols - 2 - cells)
      Snacks.image.placement._render(self, marks)
    end
    if current.previous then current.previous:close() end
    current.image, current.previous = image, nil
    api.nvim_buf_del_extmark(buf, styles, id)
    Snacks.image.placement.update(image)
  end
  if vim.fn.filereadable(file) == 1 then return place() end
  vim.fn.mkdir(cache, "p", 448)
  local temp = file .. "." .. vim.uv.hrtime() .. ".png"
  table.insert(args, temp)
  vim.system(args, {}, vim.schedule_wrap(function(result)
    if result.code == 0 and vim.uv.fs_rename(temp, file) then return place() end
    if labels[side] == current and api.nvim_buf_is_valid(buf) then text() end
  end))
end

-- One quiet line above the title: where the note lives, then its properties.
draw_bar = function()
  if not view or not view.backdrop or not view.backdrop:valid() then return end
  local buf, cols = view.backdrop.buf, vim.o.columns
  if api.nvim_buf_line_count(buf) < 3 then return end
  local file = api.nvim_buf_get_name(view.buf)
  local name = vim.fn.fnamemodify(file, ":t:r")
  local folder = vim.fs.relpath(tostring(Obsidian.workspace.root), vim.fs.dirname(file))
  local left = { { name, "Normal" } }
  if folder and folder ~= "." then table.insert(left, 1, { folder:gsub("/", " / ") .. " / ", "WritingLabel" }) end
  local used = 4
  for _, chunk in ipairs(left) do used = used + vim.fn.strdisplaywidth(chunk[1]) end
  local parts = vim.list_extend(vim.bo[view.buf].modified and { "Unsaved" } or {}, rendered and rendered.fields or {})
  while #parts > 0 and used + vim.fn.strdisplaywidth(table.concat(parts, "   ")) + 4 > cols do table.remove(parts) end
  local right = table.concat(parts, "   ")
  draw_label("left", left)
  draw_label("right", { { right, "WritingLabel" } })
end

-- Fold the frontmatter away. Moving into it reveals the YAML for editing.
local function draw_properties(opening)
  if not view or api.nvim_get_current_win() ~= view.win then return end
  local buf, row = api.nvim_get_current_buf(), vim.fn.line(".")
  -- Following a link puts the cursor on line 1 after the note is styled.
  opening = opening or view.fresh == buf
  -- Telescope may send CursorMoved before the scheduled BufEnter handler.
  if not opening and (not rendered or rendered.buf ~= buf) then return end
  local tick = vim.b.changedtick
  if rendered and rendered.buf == buf and rendered.editing == (row <= rendered.last) then
    if rendered.tick == tick then return end
    if rendered.header and vim.deep_equal(rendered.header,
        api.nvim_buf_get_lines(buf, 0, #rendered.header, false)) then
      rendered.tick = tick
      return
    end
  end
  clear_properties()
  local lines = api.nvim_buf_get_lines(buf, 0, 64, false)
  local last = lines[1] == "---" and vim.fn.index(lines, "---", 1) + 1 or 0
  if opening and row == 1 and last > 0 and api.nvim_buf_line_count(buf) > last then
    row = last + 1
    while lines[row] == "" and lines[row + 1] do row = row + 1 end
    api.nvim_win_set_cursor(0, { row, 0 })
  end
  rendered = { buf = buf, tick = tick, last = last, editing = row <= last, fields = read_properties(lines, last) }
  if last > 0 or lines[1] ~= "---" then rendered.header = vim.list_slice(lines, 1, math.max(1, last)) end
  draw_bar()
  if last == 0 or row <= last then return end
  api.nvim_buf_set_extmark(buf, properties, 0, 0, { end_row = last - 1, conceal_lines = "" })
end

local function edit_properties()
  if not view or not rendered or rendered.last == 0 then return end
  local row = vim.fn.line(".")
  if row > rendered.last then
    rendered.back = api.nvim_win_get_cursor(0)
    local back = rendered.back
    vim.fn.winrestview({ topline = 1, lnum = 2, col = 0 })
    draw_properties(false)
    rendered.back = back
  else
    local count = api.nvim_buf_line_count(0)
    local back = rendered.back or { rendered.last + 1, 0 }
    api.nvim_win_set_cursor(0, { math.min(count, math.max(back[1], rendered.last + 1)), back[2] })
    draw_properties(false)
  end
end

-- Give each heading a blank line above it, and top-level ones two. Extmarks
-- follow edits, so only redraw them when the set of gaps really changes.
local gaps = api.nvim_create_namespace("phd.gaps")
local gap_rows = {}
local function draw_gaps()
  if not view or not view:valid() then return end
  local buf = view.buf
  local tick = api.nvim_buf_get_changedtick(buf)
  if vim.b[buf].phd_gaps == tick and gap_rows.buf == buf then return end
  vim.b[buf].phd_gaps = tick
  local want, fenced, above = {}, nil, "---"
  for row, line in ipairs(api.nvim_buf_get_lines(buf, 0, -1, false)) do
    local fence = line:match("^ ? ? ?(```+)") or line:match("^ ? ? ?(~~~+)")
    if fence and (not fenced or fence:sub(1, #fenced) == fenced) then
      fenced = not fenced and fence or nil
    elseif not fenced and line:byte(1) == 35 then
      local marker = line:match("^(#+)%s+%S")
      if marker and #marker <= 6 and above ~= "---" then
        local count = (#marker == 1 and 2 or 1) - (above == "" and 1 or 0)
        if count > 0 then want[row - 1] = count end
      end
    end
    above = line
  end
  gap_rows = { buf = buf, rows = vim.deepcopy(want) }
  for _, mark in ipairs(api.nvim_buf_get_extmarks(buf, gaps, 0, -1, { details = true })) do
    if want[mark[2]] == #(mark[4].virt_lines or {}) then want[mark[2]] = nil
    else api.nvim_buf_del_extmark(buf, gaps, mark[1]) end
  end
  for row, count in pairs(want) do
    local blank = {}
    for i = 1, count do blank[i] = { { " " } } end
    api.nvim_buf_set_extmark(buf, gaps, row, 0, { virt_lines = blank, virt_lines_above = true })
  end
end

-- Rows inside fenced code, worked out once per edit.
local fences = {}
fenced_rows = function(buf)
  local tick = api.nvim_buf_get_changedtick(buf)
  if fences.buf == buf and fences.tick == tick then return fences.rows end
  local rows, open = {}, nil
  for i, line in ipairs(api.nvim_buf_get_lines(buf, 0, -1, false)) do
    local fence = line:match("^%s*(```+)") or line:match("^%s*(~~~+)")
    if fence and (not open or fence:sub(1, #open) == open) then
      open, rows[i] = not open and fence or nil, true
    elseif open then
      rows[i] = true
    end
  end
  fences = { buf = buf, tick = tick, rows = rows }
  return rows
end

-- Marks by row. Only rows that come out different are redrawn.
local function put(want, row, line, col, opts)
  local entry = want[row] or { sig = {}, marks = {} }
  want[row] = entry
  table.insert(entry.marks, { line, col, opts })
  local sig = { line - row, col, opts.end_row and opts.end_row - row or "", opts.end_col or "", opts.conceal or "", opts.conceal_lines or "", opts.virt_text_pos or "" }
  for _, chunk in ipairs(opts.virt_text or {}) do
    table.insert(sig, chunk[1])
    table.insert(sig, type(chunk[2]) == "table" and table.concat(chunk[2], ",") or chunk[2])
  end
  table.insert(entry.sig, table.concat(sig, "\1"))
end
local function apply(ns, buf, shown, want)
  local tick, count = api.nvim_buf_get_changedtick(buf), api.nvim_buf_line_count(buf)
  -- Typing within a line leaves the other rows' marks in place.
  local typing = shown.count == count and api.nvim_get_mode().mode:sub(1, 1) == "i"
  if shown.buf ~= buf or (shown.tick ~= tick and not typing) then
    if shown.buf and api.nvim_buf_is_valid(shown.buf) then api.nvim_buf_clear_namespace(shown.buf, ns, 0, -1) end
    api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    shown = { rows = {} }
  end
  local rows = {}
  for row, entry in pairs(want) do
    local sig, old = table.concat(entry.sig, "\2"), shown.rows[row]
    if old and old.sig == sig then
      rows[row], shown.rows[row] = old, nil
    else
      rows[row] = { sig = sig, marks = entry.marks, ids = {} }
    end
  end
  for _, old in pairs(shown.rows) do
    for _, id in ipairs(old.ids) do api.nvim_buf_del_extmark(buf, ns, id) end
  end
  for _, entry in pairs(rows) do
    for _, mark in ipairs(entry.marks or {}) do
      table.insert(entry.ids, api.nvim_buf_set_extmark(buf, ns, mark[1], mark[2], mark[3]))
    end
    entry.marks = nil
  end
  return { buf = buf, tick = tick, count = count, rows = rows }
end

-- Keep code off the edge of its box.
local pad, padded = api.nvim_create_namespace("phd.pad"), { rows = {} }
local function draw_padding()
  if not view or not view:valid() then return end
  local buf = view.buf
  if padded.buf == buf and padded.tick == api.nvim_buf_get_changedtick(buf) then return end
  local want = {}
  for i in pairs(fenced_rows(buf)) do
    put(want, i - 1, i - 1, 0, { virt_text = { { "  ", "WritingCode" } }, virt_text_pos = "inline", right_gravity = false })
  end
  padded = apply(pad, buf, padded, want)
end

-- Neovim wraps by the source text, so hidden TeX and citation keys break a
-- line early. Lay the visible text out again and draw it over the line's own
-- rows, hiding a blank line below for each row that is left over. The line
-- under the cursor stays as Neovim draws it.
local flow = api.nvim_create_namespace("phd.flow")
local heads, flowed, flow_queued, flow_shown = {}, nil, false, { rows = {} }

-- The text a line shows, as pieces of { text, highlights, width }.
local function cells(text)
  return text:find("[\128-\255\t]") and vim.fn.strdisplaywidth(text) or #text
end
local function near_trees(parser, first, last)
  local trees = {}
  parser:for_each_tree(function(tree, child)
    local root = tree:root()
    local r1, _, r2 = root:range()
    local lang = child:lang()
    if r1 > last or r2 < first or lang == "latex" then return end
    local query = vim.treesitter.query.get(lang, "highlights")
    if query then table.insert(trees, { root = root, first = r1, last = r2, lang = lang, query = query }) end
  end)
  return trees
end
local function visible(buf, row, line, trees, skip)
  local size, hide, over, before, hls = #line, {}, {}, {}, {}
  local function each(first, last, fn) for i = first + 1, math.min(last, size) do fn(i) end end
  local function style(first, last, name)
    each(first, last, function(i) hls[i] = hls[i] or {} table.insert(hls[i], name) end)
  end
  local function conceal(first, last, text)
    each(first, last, function(i) hide[i] = i == first + 1 and text or "" end)
  end
  for _, tree in ipairs(trees) do
    if tree.first <= row and tree.last >= row then
      for id, node, meta in tree.query:iter_captures(tree.root, buf, row, row + 1) do
        local range = vim.treesitter.get_range(node, buf, meta[id])
        local r1, c1, r2, c2 = range[1], range[2], range[4], range[5]
        if r1 <= row and r2 >= row then
          local first, last, name = r1 < row and 0 or c1, r2 > row and size or c2, tree.query.captures[id]
          if not name:find("^_") and not name:find("spell$") and name ~= "conceal" then style(first, last, "@" .. name .. "." .. tree.lang) end
          local text = meta.conceal or (meta[id] and meta[id].conceal)
          if text then conceal(first, last, text) end
        end
      end
    end
  end
  local marks = api.nvim_buf_get_extmarks(buf, -1, { row, 0 }, { row, -1 }, { details = true, overlap = true })
  table.sort(marks, function(a, b) return (a[4].priority or 0) < (b[4].priority or 0) end)
  for _, mark in ipairs(marks) do
    local d = mark[4]
    if d.ns_id ~= flow and d.ns_id ~= skip and not d.invalid then
      if d.conceal_lines or d.virt_text_win_col then return end
      local first = mark[2] < row and 0 or mark[3]
      local last = d.end_row and (d.end_row > row and size or d.end_col) or first
      if d.hl_group then style(first, last, d.hl_group) end
      if d.conceal then conceal(first, last, d.conceal) end
      local text, covered = "", 0
      for _, chunk in ipairs(d.virt_text or {}) do text = text .. chunk[1] end
      if text:find("%S") and d.virt_text_pos == "inline" then
        before[first + 1] = vim.list_extend(before[first + 1] or {}, d.virt_text)
      elseif text:find("%S") and d.virt_text_pos == "overlay" then
        over[first + 1] = d.virt_text
        local width = vim.fn.strdisplaywidth(text)
        for i = first + 1, size do
          if covered >= width then break end
          local b = line:byte(i)
          if b < 128 or b >= 192 then covered = covered + 1 end
          hide[i] = "cover"
        end
      end
    end
  end
  local pieces, changed_text = {}, false
  local function add(text, hl)
    if type(hl) == "string" and hl:find("^SnacksImage") then
      table.insert(pieces, { text, hl, vim.fn.strdisplaywidth(text) })
      return
    end
    if #text == 1 then table.insert(pieces, { text, hl, 1 }) return end
    for _, char in ipairs(vim.fn.split(text, "\\zs")) do
      table.insert(pieces, { char, hl, cells(char) })
    end
  end
  local function chunks(list) for _, chunk in ipairs(list) do add(chunk[1], chunk[2]) end end
  local starts = vim.str_utf_pos(line)
  for n, i in ipairs(starts) do
    if before[i] then chunks(before[i]) end
    if over[i] then chunks(over[i]) end
    if hide[i] then changed_text = true end
    local text = hide[i] or line:sub(i, (starts[n + 1] or size + 1) - 1)
    if text ~= "" and text ~= "cover" then add(text, hls[i] or "Normal") end
  end
  if before[size + 1] then chunks(before[size + 1]) end
  return changed_text and pieces or nil
end

local function wrap(pieces, cols, indent)
  local rows, line, used, word, size = {}, {}, 0, {}, 0
  local function newline() table.insert(rows, line) line, used = {}, indent end
  local function flush()
    if used + size > cols and #line > 0 and used > indent then
      while #line > 0 and line[#line][1] == " " do table.remove(line) end
      newline()
    end
    for _, piece in ipairs(word) do
      if used + piece[3] > cols then newline() end
      table.insert(line, piece)
      used = used + piece[3]
    end
    word, size = {}, 0
  end
  for _, piece in ipairs(pieces) do
    if piece[1] == " " then
      flush()
      if #line > 0 or #rows == 0 then
        if used < cols then table.insert(line, piece) end
        used = used + 1
      end
    else
      table.insert(word, piece)
      size = size + piece[3]
    end
  end
  flush()
  if #line > 0 then newline() end
  return rows
end

local function draw_row(want, row, col, pieces, cols)
  local used, text = 0, {}
  for _, piece in ipairs(pieces) do
    local last = text[#text]
    if last and last[2] == piece[2] or last and vim.deep_equal(last[2], piece[2]) then last[1] = last[1] .. piece[1]
    else table.insert(text, { piece[1], piece[2] }) end
    used = used + piece[3]
  end
  if used < cols then table.insert(text, { (" "):rep(cols - used), "Normal" }) end
  -- Above Snacks' own images (4096), which sit where the source text wraps.
  put(want, row, row, col, { virt_text = text, virt_text_pos = "overlay", priority = 5000 })
end

-- Rows borrowed from the space above a heading.
local lent = {}
local function gap_marks(buf, row)
  return api.nvim_buf_get_extmarks(buf, gaps, { row, 0 }, { row, -1 }, { details = true })[1]
end
local function set_gap(buf, row, count)
  local mark = gap_marks(buf, row)
  if not mark or #(mark[4].virt_lines or {}) == count then return end
  local id, blank = mark[1], {}
  for i = 1, count do blank[i] = { { " " } } end
  api.nvim_buf_set_extmark(buf, gaps, row, 0, { id = id, virt_lines = blank, virt_lines_above = true })
end

-- How tall each paragraph is away from the cursor, so it stays that tall under it.
local rest, kept = {}, {}
local function draw_paragraph(want, borrow, trees, buf, row, line, cols, cursor, inside, above_cursor)
  local rows = api.nvim_win_text_height(view.win, { start_row = row, end_row = row })
  rows = rows.all - rows.fill
  if rows < 2 then return end
  local inserting = api.nvim_get_mode().mode:sub(1, 1) == "i"
  local key, count = cols .. " " .. line, api.nvim_buf_line_count(buf)
  local known = inside and (inserting and rows - (kept.row == row and kept.count == count and kept.spare or 0) or rest[key])
  local pieces = not known and visible(buf, row, line, trees)
  if not known and not pieces then return end
  local indent = cells(line:match("^%s*"))
  local starts = { 0 }
  for i = 2, rows do
    starts[i] = vim.fn.virtcol2col(view.win, row + 1, (i - 1) * cols + indent + 1) - 1
    if starts[i] <= starts[i - 1] then return end
  end
  local blanks = 0
  for _, text in ipairs(api.nvim_buf_get_lines(buf, row + 1, row + rows, false)) do
    if text ~= "" then break end
    blanks = blanks + 1
  end
  -- The space above a heading can give up rows too.
  local gap = blanks == 0 and gap_rows.rows[row + 1]
  local room = gap or blanks
  local height = known
  if not known then
    -- With nothing to hide, fill the same rows with shorter lines, and don't
    -- leave a word or two alone on the last one.
    local laid, limit = wrap(pieces, cols, indent), cols
    local function short()
      local width = 0
      for _, piece in ipairs(laid[#laid]) do width = width + piece[3] end
      return width < cols * 0.3
    end
    if #laid < rows - room then
      while limit > cols / 2 and (#laid < rows - room or short()) do
        local shorter = wrap(pieces, limit - 1, indent)
        if #shorter > rows - room then break end
        laid, limit = shorter, limit - 1
      end
    end
    if #laid > rows then return end
    height = #laid
    if not inside then
      rest[key] = height
      for i = 1, rows do draw_row(want, row, starts[i], laid[i] or {}, i == 1 and cols or cols - indent) end
    end
  end
  local spare = math.max(0, math.min(rows - height, room))
  if inside and not inserting then kept = { row = row, count = count, spare = spare } end
  if gap and spare > 0 then
    borrow[row + 1] = spare
  elseif spare > 0 and not (inserting and above_cursor) then
    -- Hide a blank line other than the cursor's when there is one.
    local skip = blanks > spare and cursor - 1
    for blank = row + 1, row + blanks do
      if spare > 0 and blank ~= skip then
        put(want, row, blank, 0, { end_row = blank, conceal_lines = "" })
        spare = spare - 1
      end
    end
  end
end

-- Headings in the title's font, one row tall. The image's cells are drawn
-- with the headings themselves, so scrolling and edits never move an image.
local head_sizes = { 1.4, 1.2, 1.05 }
local function flow_soon()
  if flow_queued then return end
  flow_queued = true
  vim.schedule(function() flow_queued = false reflow(true) end)
end
redrawn = flow_soon
local function clear_heads()
  for _, head in pairs(heads) do if head.image then head.image:close() end end
  heads = {}
end
local function draw_head(want, row, line, cols, used)
  local marker, text = line:match("^(#+)%s+(.-)%s*#*%s*$")
  local scale = marker and head_sizes[#marker]
  if not scale or text == "" or text:find("[%c\\$%[%]*_`@]") or text:gsub("\226\128.", ""):find("[\208-\255]") then return end
  local cell = Snacks.image.terminal.size()
  local w, h = cell.cell_width * 2, cell.cell_height * 2
  local points = ("%.1f"):format(16 * scale * w / 9.6)
  local key = table.concat({ text, points, w, h, theme.paper, theme.text }, "\n")
  used[key] = true
  local head = heads[key]
  local function show()
    if head.cells and head.width <= cols then draw_row(want, row, 0, { { head.cells[1], head.cells[2], head.width } }, cols) end
  end
  if head then return show() end
  head = {}
  heads[key] = head
  local cache = vim.fn.stdpath("cache") .. "/phd-writing"
  local file = cache .. "/" .. vim.fn.sha256("head" .. key) .. ".png"
  local function place()
    if heads[key] ~= head or not view or not view.backdrop or not view.backdrop:valid() then return end
    head.width = math.floor(Snacks.image.util.dim(file).width / w + 0.5)
    local image = Snacks.image.placement.new(view.backdrop.buf, file, { inline = true, pos = { 1, 0 } })
    head.image = image
    image.state = function(self)
      local s = Snacks.image.placement.state(self)
      s.loc.width, s.loc.height = head.width, 1
      return s
    end
    image._render = function(_, marks)
      local image_cells = marks[1].virt_text[1]
      if vim.deep_equal(head.cells, image_cells) then return end
      head.cells = image_cells
      flow_soon()
    end
    Snacks.image.placement.update(image)
  end
  if vim.fn.filereadable(file) == 1 then
    place()
    return show()
  end
  vim.fn.mkdir(cache, "p", 448)
  local temp = file .. "." .. vim.uv.hrtime() .. ".png"
  vim.system({
    "magick", "-background", theme.paper, "-fill", theme.text, "-font", inter .. "Bold.ttf",
    "-pointsize", points, "-kerning", tostring(-points / 60), "label:" .. text:gsub("%%", "%%%%"),
    "-gravity", "West", "-extent", ("%%[fx:ceil(w/%f)*%f]x%d"):format(w, w, math.floor(h + 0.5)), "-depth", "8", temp,
  }, {}, vim.schedule_wrap(function(result)
    if result.code == 0 and vim.uv.fs_rename(temp, file) then place() end
  end))
end

reflow = function(force)
  if not view or not view:valid() then return end
  local buf, win = view.buf, view.win
  local info = vim.fn.getwininfo(win)[1]
  local cursor = api.nvim_win_get_cursor(win)[1]
  local from, to = cursor, cursor
  if api.nvim_get_current_win() == win and api.nvim_get_mode().mode:find("^[vV\22]") then
    from = math.min(cursor, vim.fn.line("v"))
    to = math.max(cursor, vim.fn.line("v"))
  end
  local first, last = math.max(1, info.topline - 10), math.min(api.nvim_buf_line_count(buf), info.botline + 10)
  local state = table.concat({ buf, api.nvim_buf_get_changedtick(buf), from, to, first, last, info.width }, " ")
  if state == flowed and not force then return end
  flowed = state
  local parser = vim.treesitter.get_parser(buf, "markdown", { error = false })
  if not parser then return end
  parser:parse({ first - 1, last })
  draw_gaps()
  local want, borrow, used, trees = {}, {}, {}, nil
  local fenced, images = fenced_rows(buf), inline_terminal() and vim.fn.executable("magick") == 1
  local lines = api.nvim_buf_get_lines(buf, first - 1, last, false)
  -- While typing, blank lines between a paragraph and the cursor stay visible.
  local above = from
  while above > first and lines[above - first] == "" do above = above - 1 end
  for n, line in ipairs(lines) do
    local i = first + n - 1
    local inside = i >= from and i <= to
    if not fenced[i] and i > (rendered and rendered.last or 0) then
      if line:byte(1) == 35 then
        if not inside and images and api.nvim_win_text_height(win, { start_row = i - 1, end_row = i - 1, start_vcol = 0 }).all == 1 then
          draw_head(want, i - 1, line, info.width, used)
        end
      elseif #line > info.width then
        trees = trees or near_trees(parser, first - 1, last)
        draw_paragraph(want, borrow, trees, buf, i - 1, line, info.width, cursor, inside, above < from and i == above - 1)
      end
    end
  end
  flow_shown = apply(flow, buf, flow_shown, want)
  for row in pairs(vim.tbl_extend("keep", {}, borrow, lent)) do
    if gap_rows.rows[row] then set_gap(buf, row, gap_rows.rows[row] - (borrow[row] or 0)) end
  end
  lent = borrow
  for key, head in pairs(heads) do
    if not used[key] and not key:find(theme.paper .. "\n" .. theme.text, 1, true) then
      if head.image then head.image:close() end
      heads[key] = nil
    end
  end
end

-- Show [@key] as (Author 2023). Only the key is replaced, so a page number or
-- prefix stays as typed. The line being edited shows the real text.
local cites = api.nvim_create_namespace("phd.citations")
local labels_file = vim.fn.stdpath("cache") .. "/phd-citation-labels.json"
local labels, asked, drawn, cite_shown = nil, {}, nil, { rows = {} }
local function find_citations(line)
  local found = {}
  if not line:find("@", 1, true) and not line:find("[[papers/", 1, true) then return found end
  local function blank(text) return (" "):rep(#text) end
  line = line:gsub("`[^`]*`", blank):gsub("%$[^$]+%$", blank)
  local function add(first, key, last, style)
    local extra = #key:match("[._%-]*$")
    table.insert(found, { first - 1, last - 1 - extra, key:sub(1, #key - extra), style })
  end
  for first, key, last in line:gmatch("%[%[()@([%w][%w._%-]*)()%]%]") do add(first, key, last, "text") end
  for first, key, last in line:gmatch("%[%[()papers/([%w][%w._%-]*)()%]%]") do add(first, (key:gsub("%.md$", "")), last, "text") end
  line = line:gsub("%[%[.-%]%]", blank)
  for open, inside, close in line:gmatch("()%[([^%[%]]*@[^%[%]]*)%]()") do
    if line:sub(close, close) ~= "(" and (" " .. inside):find("[%s;%-]@%w") then
      table.insert(found, { open - 1, open, mark = "(" })
      table.insert(found, { close - 2, close - 1, mark = ")" })
      for before, first, key, last in (" " .. inside):gmatch("([%s;%-])()@([%w][%w._%-]*)()") do
        add(open + first - 1 - (before == "-" and 1 or 0), key, open + last - 1, before == "-" and "year" or "cite")
      end
    end
  end
  line = line:gsub("%[[^%[%]]*%]", blank)
  for before, first, key, last in (" " .. line):gmatch("([^%w\\@._])()@([%w][%w._%-]*)()") do
    add(first - 1, key, last - 1, "text")
  end
  return found
end

local draw_outline
local typed, pause = nil, assert(vim.uv.new_timer())
local function draw_citations(force)
  if not view or not view:valid() then return end
  local buf, win = view.buf, view.win
  local mode, row = api.nvim_get_mode().mode:sub(1, 1), nil
  if api.nvim_get_current_win() == win and (mode == "i" or not vim.wo[win].concealcursor:find(mode, 1, true)) then
    row = api.nvim_win_get_cursor(win)[1]
  end
  -- A selection shows the source of every line in it.
  local other = row and mode:find("[vV\22]") and vim.fn.line("v") or row
  local from, to = math.min(row or 0, other or 0), math.max(row or 0, other or 0)
  -- Typing changes only this line, which shows its source. Look at the
  -- others again after a pause.
  local place = table.concat({ buf, api.nvim_buf_line_count(buf), from, to, view.scrolled or 0 }, " ")
  if mode == "i" and place == typed and not force then
    return pause:start(150, 0, vim.schedule_wrap(function() draw_citations(true) end))
  end
  typed = mode == "i" and place or nil
  local info = vim.fn.getwininfo(win)[1]
  local first_row, last_row = math.max(1, info.topline - 10), info.botline + 10
  local state = table.concat({ buf, api.nvim_buf_get_changedtick(buf), from, to, first_row, last_row }, " ")
  if state == drawn and not force then return reflow() end
  drawn = state
  if not labels then
    labels = vim.fn.filereadable(labels_file) == 1 and vim.json.decode(vim.fn.readfile(labels_file)[1]) or {}
  end
  local wanted, want, fenced = {}, {}, fenced_rows(buf)
  for n, line in ipairs(api.nvim_buf_get_lines(buf, first_row - 1, last_row, false)) do
    local i = first_row + n - 1
    if not fenced[i] and (i < from or i > to) then
      -- Markdown and obsidian.nvim hide the brackets. Keep them, so the line
      -- reads the same while it is edited.
      local function keep(col, hl)
        put(want, i - 1, i - 1, col, { end_col = col + 1, conceal = line:sub(col + 1, col + 1), hl_group = hl or "@markup.link.markdown_inline", priority = 5000 })
      end
      for _, c in ipairs(find_citations(line)) do
        local first, last, key = c[1], c[2], c[3]
        if c.mark then
          keep(first)
        else
          if not asked[key] then wanted[key] = true end
          local close = line:sub(1, first):match("%[%[[^%[%]]*$") and line:find("]]", last + 1, true)
          if close then
            local open = line:sub(1, first):find("%[%[[^%[%]]*$")
            keep(open - 1, "Normal")
            keep(open)
            keep(close - 1)
            keep(close, "Normal")
          end
        end
      end
    end
  end
  cite_shown = apply(cites, buf, cite_shown, want)
  reflow(true)
  local new = vim.tbl_keys(wanted)
  if #new == 0 then return end
  for _, key in ipairs(new) do asked[key] = true end
  require("phd_zotcite.reader").request("labels", table.concat(new, " "), function(reply)
    if not reply then return end
    local before = vim.deepcopy(labels)
    for key, label in pairs(reply) do labels[key] = label or nil end
    if vim.deep_equal(before, labels) then return end
    vim.fn.writefile({ vim.json.encode(labels) }, labels_file)
    draw_citations(true)
    draw_outline(true)
  end)
end
require("utils.snacks_math").moved = function() draw_citations() end

-- Keep a single Retina title per note name.
local heading
local function clear_heading()
  if heading and heading.image then heading.image:close() end
  heading = nil
end

local function clear_images()
  clear_heading()
  clear_heads()
  clear_label("left")
  clear_label("right")
end

local function draw_heading()
  if not view or not view.backdrop or not view:valid() then return end
  if not changed and api.nvim_win_get_config(view.win).hide then return end
  local buf = view.backdrop.buf
  local top, left = unpack(api.nvim_win_get_position(view.win))
  local row = top == 5 and 2 or 1
  local cols = api.nvim_win_get_width(view.win)
  local name = vim.fn.fnamemodify(api.nvim_buf_get_name(view.buf), ":t:r")
  if heading and heading.name == name and heading.left == left and heading.cols == cols and heading.top == top then
    return draw_bar()
  end
  local pad = string.rep(" ", left)
  local blank = {}
  for i = 1, top do blank[i] = pad end
  local size = math.floor(math.min(140, 54 * cols / math.max(1, vim.fn.strdisplaywidth(name))))
  -- A resize only moves the title. Keep its image.
  if heading and heading.ready and heading.name == name and heading.size == size and heading.top == top then
    heading.left, heading.cols = left, cols
    api.nvim_buf_set_lines(buf, 1, -1, false, vim.list_slice(blank, 2))
    local opts = heading.image.opts
    opts.pos, opts.range, opts.width = { row + 1, left }, { row + 1, left, row + 2, left }, cols
    -- The rows were just replaced, so redraw even if the title didn't move.
    heading.image._state = nil
    Snacks.image.placement.update(heading.image)
    return draw_bar()
  end
  clear_heading()
  local current = { name = name, left = left, cols = cols, top = top, size = size, width = vim.fn.strdisplaywidth(name) }
  heading = current
  api.nvim_buf_set_lines(buf, 1, -1, false, vim.list_slice(blank, 2))
  local function fallback()
    if heading ~= current or current.ready or not api.nvim_buf_is_valid(buf) then return end
    api.nvim_buf_set_extmark(buf, styles, row + 1, 0, {
      id = 1, virt_text = { { name, "WritingHeading" } }, virt_text_win_col = left,
    })
  end
  api.nvim_buf_clear_namespace(buf, styles, 0, -1)
  draw_bar()
  if not inline_terminal() or vim.fn.executable("magick") ~= 1
    or name == "" or name:find("^@") or name:find("[%c\\]") or size < 60 then
    return fallback()
  end

  local cache = vim.fn.stdpath("cache") .. "/phd-writing"
  local file = cache .. "/" .. vim.fn.sha256("v5" .. size .. theme.paper .. theme.text .. name) .. ".png"
  local function place()
    if heading ~= current or not api.nvim_buf_is_valid(buf) then return end
    current.image = Snacks.image.placement.new(buf, file, {
      inline = true, conceal = true, height = 2, width = cols,
      pos = { row + 1, left }, range = { row + 1, left, row + 2, left },
      on_update = function(p)
        if heading ~= current then return end
        current.ready = true
        api.nvim_buf_del_extmark(buf, styles, 1)
      end,
    })
    if current.image:ready() then Snacks.image.placement.update(current.image) end
  end

  -- Leave space for the large title while it loads. If the renderer is
  -- unavailable or slow a text title will still appear.
  vim.defer_fn(fallback, 180)
  if vim.fn.filereadable(file) == 1 then return place() end
  if vim.fn.mkdir(cache, "p", 448) == 0 and vim.fn.isdirectory(cache) == 0 then return fallback() end
  local temp = file .. "." .. vim.uv.hrtime() .. ".png"
  vim.system({
    "magick", "-background", theme.paper, "-fill", theme.text, "-font", inter .. "Bold.ttf",
    "-pointsize", tostring(size), "-kerning", tostring(-size / 40), "label:" .. name:gsub("%%", "%%%%"),
    "-gravity", "West", "-extent", "x160+0+2", "-depth", "8", temp,
  }, {}, vim.schedule_wrap(function(result)
    if result.code == 0 and vim.uv.fs_rename(temp, file) then return place() end
    vim.uv.fs_unlink(temp)
    fallback()
  end))
end

-- Headings, links and backlinks in the left margin. Without room for them,
-- the pane opens over the note only while it is in use.
local outline = { ns = api.nvim_create_namespace("phd.outline"), on = true, items = {}, back = {}, timer = assert(vim.uv.new_timer()) }

-- Neovim repaints a float in the menu color when it regains focus, unless this
-- is set again.
local function repaint(win)
  vim.schedule(function()
    if not api.nvim_win_is_valid(win) then return end
    local groups = vim.wo[win].winhighlight
    vim.wo[win][0].winhighlight = ""
    vim.wo[win][0].winhighlight = groups
  end)
end

local function outline_focused()
  return outline.win and api.nvim_win_is_valid(outline.win) and api.nvim_get_current_win() == outline.win
end

local function close_outline()
  if outline.win and api.nvim_win_is_valid(outline.win) then api.nvim_win_close(outline.win, true) end
  outline.win = nil
end

local function find_outline(buf)
  local heads, links, seen, fenced = {}, {}, {}, fenced_rows(buf)
  local function blank(text) return (" "):rep(#text) end
  local function link(row, col, text, key, id)
    if not seen[id] then table.insert(links, { row = row, col = col, text = text, key = key }) end
    seen[id] = true
  end
  for row, line in ipairs(api.nvim_buf_get_lines(buf, 0, -1, false)) do
    if row > (rendered and rendered.buf == buf and rendered.last or 0) and not fenced[row] then
      local marker, title = line:match("^ ? ? ?(#+)%s+(.-)%s*#*%s*$")
      if marker and #marker <= 6 and title ~= "" then
        title = title:gsub("%[%[[^%]]-|(.-)%]%]", "%1"):gsub("%[%[(.-)%]%]", "%1"):gsub("%[(.-)%]%(.-%)", "%1"):gsub("[*`]", "")
        table.insert(heads, { row = row, col = 0, text = title, level = #marker })
      end
      local found = {}
      for _, c in ipairs(find_citations(line)) do
        if c[3] then
          local label = labels and labels[c[3]]
          table.insert(found, { c[1], label and label[1] .. " (" .. label[2] .. ")" or "@" .. c[3], c[3], "@" .. c[3] })
        end
      end
      local plain = line:gsub("`[^`]*`", blank):gsub("%$[^$]+%$", blank)
      for bang, col, target in plain:gmatch("(!?)()%[%[(.-)%]%]") do
        if bang == "" and not target:find("^@") and not target:find("^papers/") then
          local path, alias = target:match("^(.-)|(.*)$")
          table.insert(found, { col - 1, alias or target, nil, path or target })
        end
      end
      for bang, col, text, url in plain:gmatch("(!?)()%[([^%[%]]+)%]%(([^()]+)%)") do
        if bang == "" then table.insert(found, { col - 1, text, nil, url }) end
      end
      table.sort(found, function(a, b) return a[1] < b[1] end)
      for _, f in ipairs(found) do link(row, unpack(f)) end
    end
  end
  return heads, links
end

local function find_backlinks(buf)
  outline.back = {}
  require("obsidian.note").from_buffer(buf):backlinks_async({}, function(matches)
    if not view or view.buf ~= buf then return end
    local back, seen = {}, { [api.nvim_buf_get_name(buf)] = true }
    for _, m in ipairs(matches) do
      local path = tostring(m.path)
      if not seen[path] then table.insert(back, { path = path, line = m.line, text = vim.fn.fnamemodify(path, ":t:r") }) end
      seen[path] = true
    end
    table.sort(back, function(a, b) return a.text < b.text end)
    outline.back = back
    draw_outline(true)
  end)
end

local function fill_outline(cols)
  local heads, links = find_outline(view.buf)
  local lines, items, top = {}, {}, 6
  for _, h in ipairs(heads) do top = math.min(top, h.level) end
  local function add(text, item)
    if vim.fn.strdisplaywidth(text) > cols - 1 then
      while vim.fn.strdisplaywidth(text) > cols - 2 do text = vim.fn.strcharpart(text, 0, vim.fn.strchars(text) - 1) end
      text = text .. "…"
    end
    table.insert(lines, text)
    items[#lines] = item
  end
  for _, h in ipairs(heads) do add("  " .. ("  "):rep(h.level - top) .. h.text, h) end
  for _, group in ipairs({ { "Links", links }, { "Backlinks", outline.back } }) do
    if #group[2] > 0 then
      if #lines > 0 then add("") end
      add("  " .. group[1])
      for _, item in ipairs(group[2]) do add("  " .. item.text, item) end
    end
  end
  if #lines == 0 then add("  No headings or links") end
  outline.items = items
  if vim.deep_equal(lines, api.nvim_buf_get_lines(outline.buf, 0, -1, false)) then return end
  vim.bo[outline.buf].modifiable = true
  api.nvim_buf_set_lines(outline.buf, 0, -1, false, lines)
  vim.bo[outline.buf].modifiable = false
end

-- Brighten the section being read, and keep it in sight.
local function mark_outline(force)
  local row, current = api.nvim_win_get_cursor(view.win)[1], nil
  local count = api.nvim_buf_line_count(outline.buf)
  for i = 1, count do
    local item = outline.items[i]
    if item and item.level and item.row <= row then current = i end
  end
  local state = (current or 0) .. (outline_focused() and " focused" or "")
  if state == outline.marked and not force then return current end
  outline.marked = state
  api.nvim_buf_clear_namespace(outline.buf, outline.ns, 0, -1)
  for i = 1, count do
    if outline.items[i] and not outline.items[i].level then
      api.nvim_buf_set_extmark(outline.buf, outline.ns, i - 1, 0, { line_hl_group = "WritingOutlineLink" })
    end
  end
  if current then
    api.nvim_buf_set_extmark(outline.buf, outline.ns, current - 1, 0, {
      line_hl_group = "WritingHeading", virt_text = { { "▎", "WritingCitation" } }, virt_text_pos = "overlay",
    })
  end
  if not outline_focused() then api.nvim_win_set_cursor(outline.win, { current or 1, 0 }) end
  return current
end

local function leave_outline(restore)
  local from = outline.from
  outline.from = nil
  if not view or not view:valid() then return end
  if restore and from then api.nvim_win_call(view.win, function() vim.fn.winrestview(from) end) end
  api.nvim_set_current_win(view.win)
end

local function choose_outline(row)
  local item = outline.items[row or vim.fn.line(".")]
  if not item then return end
  leave_outline(true)
  if item.path then
    vim.cmd("hide edit " .. vim.fn.fnameescape(item.path))
    return api.nvim_win_set_cursor(0, { item.line, 0 })
  end
  vim.cmd("normal! m'")
  api.nvim_win_set_cursor(0, { item.row, item.col })
  if item.level then return vim.cmd("normal! zt") end
  if not item.key then return require("obsidian.actions").follow_link() end
  local paper = vim.fs.joinpath(tostring(Obsidian.workspace.root), "papers", item.key .. ".md")
  if vim.uv.fs_stat(paper) and paper ~= api.nvim_buf_get_name(0) then
    vim.cmd("hide edit " .. vim.fn.fnameescape(paper))
  end
end

-- Neovim moves a click in empty space to the nearest line. Only a press and
-- release on an item's own text opens it.
local function outline_mouse(buf)
  local function over()
    local mouse = vim.fn.getmousepos()
    -- Ignore clicks beside the note. They land on the covered window.
    if view and mouse.winid == view.parent_win then return true end
    if not outline.win or mouse.winid ~= outline.win then return false end
    local row = vim.fn.line("w0", outline.win) + mouse.winrow - 1
    local text = api.nvim_buf_get_lines(outline.buf, row - 1, row, false)[1] or ""
    local hit = mouse.wincol > #text:match("^ *") and mouse.wincol <= vim.fn.strdisplaywidth(text)
    return true, hit and outline.items[row] and row or nil
  end
  local function map(key, action)
    vim.keymap.set({ "n", "x", "i" }, key, action, { buffer = buf, expr = true, desc = "Outline mouse" })
  end
  for _, key in ipairs({ "<LeftMouse>", "<2-LeftMouse>", "<3-LeftMouse>", "<4-LeftMouse>" }) do
    map(key, function()
      outline.pressed, outline.hit = over()
      return outline.pressed and "" or key
    end)
  end
  map("<LeftDrag>", function() return outline.pressed and "" or "<LeftDrag>" end)
  map("<LeftRelease>", function()
    if not outline.pressed then return "<LeftRelease>" end
    local _, row = over()
    local hit = outline.hit
    outline.pressed, outline.hit = false, nil
    if row and row == hit then
      vim.schedule(function()
        if api.nvim_get_mode().mode ~= "n" then
          vim.cmd.stopinsert()
          vim.cmd("normal! \27")
        end
        choose_outline(row)
      end)
    end
    return ""
  end)
end

local function step_outline(by)
  local row = vim.fn.line(".") + by
  while row >= 1 and row <= vim.fn.line("$") and not outline.items[row] do row = row + by end
  if outline.items[row] then api.nvim_win_set_cursor(0, { row, 0 }) end
end

local function toggle_outline()
  if outline_focused() then
    outline.on = false
    leave_outline(true)
    return close_outline()
  end
  if not view then return end
  outline.on = true
  draw_outline(true, true)
end

local function outline_buffer()
  if outline.buf and api.nvim_buf_is_valid(outline.buf) then return end
  outline.buf = api.nvim_create_buf(false, true)
  vim.bo[outline.buf].modifiable = false
  local function map(keys, action, desc)
    for key in keys:gmatch("%S+") do vim.keymap.set("n", key, action, { buffer = outline.buf, desc = desc, nowait = true }) end
  end
  map("j <Down>", function() step_outline(1) end, "Next")
  map("k <Up>", function() step_outline(-1) end, "Previous")
  map("<CR>", function() choose_outline() end, "Open")
  map("q <Esc>", function() leave_outline(true) end, "Back to the note")
  vim.keymap.set("n", "<leader>of", toggle_outline, { buffer = outline.buf, desc = "Hide outline" })
  outline_mouse(outline.buf)
  -- The other note shortcuts act on the note, not on this pane.
  for key in ("oo on os ot ob oh og op oe ow ol"):gmatch("%S+") do
    vim.keymap.set("n", "<leader>" .. key, function()
      leave_outline(true)
      api.nvim_feedkeys(vim.keycode("<leader>" .. key), "m", false)
    end, { buffer = outline.buf })
  end
  api.nvim_create_autocmd("WinEnter", { group = group, buffer = outline.buf, callback = function()
    if not view or not view:valid() then return end
    outline.from = api.nvim_win_call(view.win, vim.fn.winsaveview)
    vim.wo[outline.win].cursorline = true
    repaint(outline.win)
  end })
  api.nvim_create_autocmd("WinLeave", { group = group, buffer = outline.buf, callback = function()
    if outline.win and api.nvim_win_is_valid(outline.win) then vim.wo[outline.win].cursorline = false end
    vim.schedule(function() draw_outline() end)
  end })
  -- Show the part of the note under the cursor. Leaving puts it back.
  api.nvim_create_autocmd("CursorMoved", { group = group, buffer = outline.buf, callback = function()
    local row = vim.fn.line(".")
    local item = outline.items[row]
    if not outline.from or row == outline.row or not item or not item.row then return end
    outline.row = row
    api.nvim_win_call(view.win, function()
      api.nvim_win_set_cursor(0, { item.row, item.col })
      vim.cmd("normal! " .. (item.level and "zt" or "zz"))
    end)
    mark_outline()
  end })
end

draw_outline = function(force, enter)
  if not view or not view:valid() or api.nvim_win_get_config(view.win).hide then return end
  local top, left = unpack(api.nvim_win_get_position(view.win))
  local fits = left >= 24
  if not outline.on or not (fits or enter or outline_focused()) then return close_outline() end
  outline_buffer()
  local cols = fits and math.min(34, left - 4) or math.min(34, vim.o.columns - 4)
  local config = { relative = "editor", row = top, col = 1, width = cols, height = api.nvim_win_get_height(view.win), zindex = 41 }
  local place = vim.inspect({ config, fits })
  if not outline.win or not api.nvim_win_is_valid(outline.win) then
    outline.win = api.nvim_open_win(outline.buf, false, vim.tbl_extend("error", config, { style = "minimal", border = "none", noautocmd = true }))
    Snacks.util.wo(outline.win, { wrap = false, winfixbuf = true, foldenable = false, scrolloff = 2 })
    outline.place = nil
  end
  if outline.place ~= place then
    api.nvim_win_set_config(outline.win, config)
    vim.wo[outline.win].winhighlight = "CursorLine:PmenuSel,NormalFloat:" .. (fits and "WritingLabel" or "WritingOutlineOver")
    outline.place, force = place, true
  end
  local buf, tick = view.buf, api.nvim_buf_get_changedtick(view.buf)
  if outline.note ~= buf then
    outline.note, force = buf, true
    find_backlinks(buf)
  end
  if force or outline.tick ~= tick then
    outline.tick, force = tick, true
    fill_outline(cols)
  end
  local current = mark_outline(force)
  if not enter then return end
  outline.row = current or next(outline.items) and math.min(unpack(vim.tbl_keys(outline.items))) or 1
  api.nvim_win_set_cursor(outline.win, { outline.row, 0 })
  api.nvim_set_current_win(outline.win)
end

-- Apply after Zen has synchronized the new buffer with the underlying
-- window. Otherwise Neovim also copies the title and margins into that window.
local settle = assert(vim.uv.new_timer())
local function layout(resize)
  Snacks.util.wo(view.win, {
    number = false, relativenumber = false, signcolumn = "no", foldcolumn = "0",
    fillchars = "eob: ", cursorline = false, wrap = true, linebreak = true,
    breakindent = true, smoothscroll = true, scrolloff = 3, conceallevel = 2,
    winbar = "", foldenable = false, winhighlight = "NormalFloat:Normal",
  })
  vim.w[view.win].phd_writing = true
  -- Fold the covered window to one line so each edit is highlighted once.
  if view.parent_win and api.nvim_win_is_valid(view.parent_win) then
    Snacks.util.wo(view.parent_win, { foldmethod = "expr", foldexpr = "1", foldlevel = 0, foldminlines = 0, foldenable = true })
  end
  local opening = not rendered or rendered.buf ~= view.buf
  draw_properties(opening)
  draw_heading()
  draw_gaps()
  draw_padding()
  draw_citations()
  draw_outline()
  local session = sessions[view.buf]
  if session and (opening or resize) then
    session.span = nil
    session:update()
  end
  if opening and view.show_note then view.show_note() end
end

-- iTerm reports its new grid after applying the font. Show the paper while
-- the grid changes, but don't wait indefinitely if the size stays the same.
local function open_layout(win)
  local apply_profile = can_style_terminal()
  -- At startup the font is already on its way, and may have arrived.
  local resizing = apply_profile and win.backdrop ~= nil and not (changed and styled_cols ~= vim.o.columns)
  local opening_buf, waiting = win.buf, false
  local function reveal()
    if view == win and win:valid() then
      api.nvim_win_set_config(win.win, { hide = false })
    end
    if waiting then vim.on_key(nil, styles) end
    waiting = false
    draw_outline()
  end
  local function pending_math()
    local session = sessions[opening_buf]
    if not session or win.buf ~= opening_buf then return false end
    local info = vim.fn.getwininfo(win.win)[1]
    for _, p in pairs(session.imgs) do
      local r = p.opts.range
      if p.opts.type == "math" and not p._state and r[1] <= info.botline and r[3] >= info.topline then
        return true
      end
    end
    return false
  end
  local function show_note()
    if resizing or waiting then return end
    opening_buf = win.buf
    if not pending_math() then
      if api.nvim_win_get_config(win.win).hide then reveal() end
      return
    end
    -- On a cold open, show the title while TeX runs, then reveal the paper
    -- in one frame. Never block input or wait indefinitely on invalid TeX.
    waiting = true
    api.nvim_win_set_config(win.win, { hide = true })
    local deadline = vim.uv.hrtime() + 150e6
    vim.on_key(function() if waiting then vim.schedule(reveal) end end, styles)
    local function check()
      if not waiting then return end
      if view ~= win or not win:valid() or vim.uv.hrtime() >= deadline or not pending_math() then
        return reveal()
      end
      vim.defer_fn(check, 16)
    end
    vim.defer_fn(check, 16)
  end
  if apply_profile and win.backdrop then win.show_note = show_note end
  local function resize()
    if view ~= win or not win:valid() then return end
    restore_images()
    if resizing then
      layout(true)
      resizing = false
      return show_note()
    end
    -- Follow a drag cheaply, then place the equations once it stops.
    layout()
    settle:start(60, 0, vim.schedule_wrap(function()
      if view == win and win:valid() then layout(true) end
    end))
  end
  win:on("VimResized", resize)
  win:on("WinClosed", function() if waiting then reveal() end end, { win = true })
  if resizing then api.nvim_win_set_config(win.win, { hide = true }) end
  layout()
  if not apply_profile then return end

  -- Let the picker finish opening the note and flush the old grid before
  -- iTerm shrinks it. Otherwise the wide rows wrap into the shell history.
  vim.schedule(function()
    if view ~= win or not win:valid() or vim.v.exiting ~= vim.NIL then return end
    vim.cmd.redraw()
    terminal(true)
    vim.defer_fn(function() if resizing and not waiting then resize() end end, 110)
  end)
end

-- :x and :wq have already written by QuitPre. Run Neovim's normal exit
-- checks on the last real window, and restore focus if it cancels the quit.
local function quit_note(win, parent)
  if view ~= win or api.nvim_get_current_win() ~= win.win then return end
  if #api.nvim_list_tabpages() ~= 1 or vim.fn.winlayout()[2] ~= parent then return end
  if api.nvim_win_get_buf(parent) ~= win.buf then return end
  win.quitting = true
  api.nvim_set_current_win(parent)
  vim.schedule(function()
    win.quitting = nil
    if vim.v.exiting == vim.NIL and view == win and api.nvim_get_current_win() == parent then
      win:focus()
    end
  end)
end

-- Neovim remembers window options per note, including the covered window's
-- fold. Undo it wherever that note is shown normally.
local fold_options = { "foldmethod", "foldexpr", "foldlevel", "foldminlines", "foldenable" }
local function unfold(win)
  if vim.wo[win].foldexpr ~= "1" then return end
  vim.wo[win].foldmethod = "manual"
  api.nvim_win_call(win, function() vim.cmd("normal! zE") end)
  local folds = {}
  for _, name in ipairs(fold_options) do folds[name] = api.nvim_get_option_value(name, { scope = "global" }) end
  Snacks.util.wo(win, folds)
end

local refresh_math
local function start()
  if view or not enabled or not note() or api.nvim_win_get_config(0).relative ~= "" then return end
  if not Snacks or (Snacks.zen.win and Snacks.zen.win:valid()) then return end
  local parent = api.nvim_get_current_win()
  local old_cmdheight, old_footer = vim.o.cmdheight, api.nvim__ns_get(footer)
  local old_mouse, old_breakat = vim.o.mousescroll, vim.o.breakat
  local restore_math
  unfold(parent)
  local folds = {}
  for _, name in ipairs(fold_options) do folds[name] = vim.wo[parent][name] end
  apply_colors()
  resend_images()
  prepare_images(api.nvim_get_current_buf())
  vim.o.cmdheight = 0
  -- Break lines only at spaces, so a citation key never splits.
  vim.o.breakat = " \t"
  Snacks.zen({
    center = false, toggles = {},
    win = {
      width = function() return math.max(1, math.min(width, vim.o.columns - 4)) end,
      -- Bar, gap, title, gap. Short windows drop the gaps.
      row = function() return vim.o.lines < 24 and 3 or 5 end,
      height = function() return math.max(1, vim.o.lines - (vim.o.lines < 24 and 4 or 6)) end,
      border = "none", backdrop = { bg = theme.paper, blend = 0, win = { wo = { winhighlight = "NormalFloat:Normal" } } },
      wo = { winhighlight = "NormalFloat:Normal" },
    },
    on_open = function(win)
      view = win
      win.parent_win = parent
      restore_math, refresh_math = writing_math(win)
      -- 'mousescroll' is global. Leave horizontal scrolling and pickers alone.
      local wheel = "ver:1," .. (old_mouse:match("hor:%d+") or "hor:6")
      local function focus()
        vim.o.mousescroll = api.nvim_get_current_win() == win.win and wheel or old_mouse
      end
      win:on("WinEnter", focus)
      focus()
      api.nvim__ns_set(footer, { wins = { parent } })

      -- MiniFiles can open the note behind its picker. Return directly to
      -- the writing window instead of focusing the parent and restarting Zen.
      local explorer = MiniFiles and MiniFiles.get_explorer_state()
      if explorer and explorer.target_window == parent then MiniFiles.set_target_window(win.win) end

      win:on("QuitPre", function() quit_note(win, parent) end)
      open_layout(win)
      -- Keep the next few rows ready during a continuous wheel gesture.
      -- The normal Snacks debounce runs only after scrolling stops.
      win:on("WinScrolled", function()
        if view ~= win or not win:valid() then return end
        if sessions[win.buf] then sessions[win.buf]:update() end
        win.scrolled = (win.scrolled or 0) + 1
        draw_citations()
      end)
    end,
    on_close = function(shown)
      view = nil
      close_outline()
      outline.note, outline.from = nil, nil
      settle:stop()
      restore_colors()
      if api.nvim_win_is_valid(parent) then
        vim.wo[parent].foldmethod = "manual"
        api.nvim_win_call(parent, function() vim.cmd("normal! zE") end)
        Snacks.util.wo(parent, folds)
      end
      restore_math()
      vim.o.mousescroll, vim.o.breakat = old_mouse, old_breakat
      clear_images()
      clear_properties()
      if api.nvim_buf_is_valid(shown.buf) then
        api.nvim_buf_clear_namespace(shown.buf, gaps, 0, -1)
        api.nvim_buf_clear_namespace(shown.buf, cites, 0, -1)
        api.nvim_buf_clear_namespace(shown.buf, flow, 0, -1)
        api.nvim_buf_clear_namespace(shown.buf, pad, 0, -1)
        padded = { rows = {} }
        drawn, flowed, flow_shown, cite_shown, lent = nil, nil, { rows = {} }, { rows = {} }, {}
        vim.b[shown.buf].phd_gaps = nil
      end
      api.nvim__ns_set(footer, old_footer)
      vim.o.cmdheight = old_cmdheight
      terminal(false)
    end,
  })
  -- Style a new note before it is ever drawn, even while a picker keeps the
  -- focus. Zen's own handler, added just above, has to copy the buffer first.
  if view then
    view:on("BufWinEnter", function(win)
      if view ~= win or not win:valid() or api.nvim_get_current_win() ~= win.win or not note() then return end
      layout()
      win.fresh = win.buf
    end)
  end
end

local function toggle()
  enabled = not view
  if view then view:close() else start() end
end

local function property(lines, key)
  if lines[1] ~= "---" then return end
  for i = 2, #lines do
    if lines[i] == "---" then return end
    local value = lines[i]:match("^" .. key .. ":%s*(.-)%s*$")
    if value then
      value = value:gsub("^([\"'])(.*)%1$", "%2")
      return value ~= "" and value or nil
    end
  end
end

-- Citation keys in the note, including links to paper notes.
local function citations(text)
  local found = {}
  text = ("\n" .. text):gsub("\n```.-\n```", "\n"):gsub("`[^`\n]*`", "")
  for before, key in (" " .. text):gmatch("([^%w\\])@([%w][%w._%-]*)") do found[(key:gsub("[._%-]+$", ""))] = true end
  for key in text:gmatch("%[%[papers/([%w._%-]+)%]%]") do found[key:gsub("%.md$", "")] = true end
  return vim.tbl_keys(found)
end

-- Put what Molten shows under each cell into the exported copy. Nothing runs.
local function add_outputs(lines)
  if not package.loaded["output_window"] then return end
  local outputs, notify = {}, vim.notify
  vim.notify = function() end
  for _, kernel in ipairs(vim.fn.MoltenRunningKernels(true)) do
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir)
    vim.cmd("MoltenSave " .. dir .. "/cells.json " .. kernel)
    for i, cell in ipairs(vim.json.decode(table.concat(vim.fn.readfile(dir .. "/cells.json"), "\n")).cells) do
      local row, blocks, printed = cell.span["end"].lineno + 1, {}, ""
      while lines[row] and not lines[row]:match("^%s*[`~][`~][`~]+%s*$") do row = row + 1 end
      local function flush()
        if printed:find("%S") then vim.list_extend(blocks, { "", "``````{.output}", (printed:gsub("%s+$", "")), "``````" }) end
        printed = ""
      end
      for j, chunk in ipairs(cell.chunks) do
        local image = chunk.data["image/png"] or chunk.data["image/jpeg"]
        if image then
          flush()
          local path = ("%s/%d-%d.%s"):format(dir, i, j, chunk.data["image/png"] and "png" or "jpg")
          local file = assert(io.open(path, "wb"))
          file:write(vim.base64.decode((image:gsub("%s", ""))))
          file:close()
          vim.list_extend(blocks, { "", "![](" .. path .. "){.output}" })
        else
          local text = (chunk.data["text/plain"] or ""):gsub("\27%[[%d;]*m", "")
          printed = printed .. text .. (text:sub(-1) == "\n" and "" or "\n")
        end
      end
      flush()
      if #blocks > 0 and lines[row] then
        local indent = lines[row]:match("^%s*")
        -- Lines run one at a time each have their own output.
        outputs[row] = (outputs[row] or "") .. (table.concat(blocks, "\n") .. "\n"):gsub("\n", "\n" .. indent)
      end
    end
  end
  -- Molten announces each save a moment later.
  vim.schedule(function() vim.notify = notify end)
  for row, output in pairs(outputs) do lines[row] = lines[row] .. "\n" .. output end
end

local function export()
  vim.cmd("silent update")
  local root, source = tostring(Obsidian.workspace.root), api.nvim_buf_get_name(0)
  local name = vim.fn.fnamemodify(source, ":t:r")
  local pdf = root .. "/exports/" .. name .. ".pdf"
  vim.fn.mkdir(root .. "/exports", "p")
  local args = {
    "pandoc", "-", "-o", pdf, "--pdf-engine=" .. root .. "/templates/tectonic",
    "-f", "markdown+autolink_bare_uris+wikilinks_title_after_pipe+lists_without_preceding_blankline+tex_math_single_backslash-blank_before_header-blank_before_blockquote",
    "-H", root .. "/templates/export.tex", "--resource-path", vim.fs.dirname(source) .. ":" .. root .. ":" .. vim.fn.expand("~/Zotero/styles"),
    "--lua-filter", root .. "/templates/links.lua",
    "-V", "geometry:tmargin=2.5cm,bmargin=2cm,lmargin=1in,rmargin=1in", "-V", "fontsize=11pt",
    "-V", "colorlinks", "-V", "linkcolor=link", "-V", "citecolor=link", "-V", "urlcolor=link",
  }
  local lines = api.nvim_buf_get_lines(0, 0, 64, false)
  if not property(lines, "title") then vim.list_extend(args, { "-M", "title=" .. name }) end
  local course = property(lines, "course")
  if course then vim.list_extend(args, { "-M", "subtitle=" .. course }) end
  vim.notify("Exporting " .. name .. "…")
  local text = table.concat(api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  -- Pandoc doesn't read ```{r} as code, but it does ```r.
  local shown = vim.split(text, "\n")
  add_outputs(shown)
  local input = table.concat(shown, "\n"):gsub("(\n%s*[`~][`~][`~]+)%s*{(%a[%w+-]*)[^}\n]*}", "%1%2")
  -- Lists and indented text can hold code without a fence.
  if not (input:find("```") or input:find("~~~") or input:find("\n%s*\t") or input:find("\n    ")) then
    table.insert(args, 6, "-H")
    table.insert(args, 7, root .. "/templates/nocode.tex")
  end
  local cache = vim.fn.stdpath("cache") .. "/phd-writing"
  vim.fn.mkdir(cache, "p")
  local env = { PHD_AUX = cache .. "/" .. vim.fn.sha256(source):sub(1, 16) .. ".aux" }
  local function run()
    vim.system(args, { text = true, cwd = root, stdin = input, env = env }, vim.schedule_wrap(function(result)
      if result.code == 0 then return require("phd_zotcite.beside")(pdf) end
      local message = vim.trim(result.stderr)
      -- TeX counts lines in Pandoc's output, so show that line instead.
      local line, problem = message:match("error: [%w_]+%.tex:(%d+): ([^\n]+)")
      if line then
        args[4] = "-"
        vim.list_extend(args, { "-s", "-t", "latex" })
        local tex = vim.split(vim.system(args, { text = true, cwd = root, stdin = input }):wait().stdout, "\n")
        message = problem .. " in or just above:\n" .. (tex[tonumber(line)] or "")
      end
      vim.notify("Couldn't export " .. name .. "\n" .. message, vim.log.levels.ERROR)
    end))
  end
  local keys = citations(text)
  if #keys == 0 then return run() end
  require("phd_zotcite.reader").request("bibliography", table.concat(keys, " "), function(found)
    if found and #found.items > 0 then
      local bib = vim.fn.tempname() .. ".json"
      vim.fn.writefile({ vim.json.encode(found.items) }, bib)
      vim.list_extend(args, { "--citeproc", "--bibliography", bib, "-M", "link-citations=true", "--csl", root .. "/templates/numbered.csl" })
      if not ("\n" .. text):find("\n#+ *References *\n?") then
        vim.list_extend(args, { "-M", "reference-section-title=References" })
      end
    end
    if found and #found.missing > 0 then
      vim.notify("Not in Zotero: " .. table.concat(found.missing, ", "), vim.log.levels.WARN)
    end
    run()
  end)
end

-- Start a homework from templates/homework.md. The course carries over.
local function homework()
  local root = tostring(Obsidian.workspace.root)
  local dir = root .. "/homework"
  local latest, course = 0, ""
  for file in vim.fs.dir(dir) do
    local path = dir .. "/" .. file
    if file:match("%.md$") and vim.fn.getftime(path) > latest then
      latest, course = vim.fn.getftime(path), property(vim.fn.readfile(path, "", 64), "course") or ""
    end
  end
  vim.ui.input({ prompt = "Homework title: ", default = "HW " }, function(title)
    title = vim.trim(title or "")
    if title == "" then return end
    vim.ui.input({ prompt = "Course: ", default = course }, function(answer)
      if not answer then return end
      local path = dir .. "/" .. title:gsub("[/\\:#^|%[%]]", "") .. ".md"
      if not vim.uv.fs_stat(path) then
        vim.fn.mkdir(dir, "p")
        local values = { title = title, course = vim.trim(answer), date = os.date("%B %d, %Y"):gsub(" 0", " ") }
        local text = table.concat(vim.fn.readfile(root .. "/templates/homework.md"), "\n")
        vim.fn.writefile(vim.split(text:gsub("{{(%w+)}}", values), "\n"), path)
      end
      vim.cmd("edit " .. vim.fn.fnameescape(path))
    end)
  end)
end

vim.keymap.set("n", "<leader>oh", homework, { desc = "New homework" })

vim.keymap.set("n", "<leader>og", function()
  local root, t = tostring(Obsidian.workspace.root), view and theme or themes.dark
  local c = code_colors[t == themes.light and "light" or "dark"]
  local function read_labels()
    labels = labels or vim.fn.filereadable(labels_file) == 1 and vim.json.decode(vim.fn.readfile(labels_file)[1]) or {}
    return labels
  end
  dofile(root .. "/.graph.lua")({
    root = root, find_citations = find_citations, labels = read_labels,
    request = function(keys, done)
      require("phd_zotcite.reader").request("labels", table.concat(keys, " "), function(reply)
        for key, label in pairs(reply or {}) do labels[key] = label or nil end
        done()
      end)
    end,
    colors = {
      Page = { fg = t.text, bg = t.paper }, Picked = { fg = t.strong, bg = t.visual, bold = true },
      Near = { fg = t.text }, Far = { fg = t.muted }, Link = { fg = t.selection }, Lit = { fg = t.accent },
      papers = { fg = c.string }, daily = { fg = c.keyword }, concepts = { fg = c.type }, thesis = { fg = c.control },
      homework = { fg = c.number }, commands = { fg = c.call }, missing = { fg = t.muted }, other = { fg = t.text },
    },
  })
end, { desc = "Graph of the vault" })

-- $$ or mm twice on its own line opens an equation block, unless it closes one.
local ls = require("luasnip")
local function opens_block()
  if not note() then return false end
  local row, fenced, count = vim.fn.line("."), fenced_rows(0), 0
  for i, line in ipairs(api.nvim_buf_get_lines(0, 0, row - 1, false)) do
    if not fenced[i] then count = count + select(2, line:gsub("%$%$", "")) end
  end
  return not fenced[row] and count % 2 == 0
end
local function block() return { ls.text_node({ "$$", "" }), ls.insert_node(1), ls.text_node({ "", "$$" }) } end
ls.add_snippets("markdown", {
  ls.snippet({ trig = "$$", wordTrig = false, snippetType = "autosnippet" }, block(), {
    condition = function(before)
      return before:find("^%s*%$%$$") and api.nvim_get_current_line() == before and opens_block()
    end,
  }),
  -- The first mm has already become $$, with the cursor in between.
  ls.snippet({
    trig = "$mm", wordTrig = false, snippetType = "autosnippet", priority = 2000,
    resolveExpandParams = function(_, before)
      if not before:find("^%s*%$mm$") or api.nvim_get_current_line() ~= before .. "$" or not opens_block() then return end
      ls.unlink_current()
      local row = vim.fn.line(".") - 1
      return { clear_region = { from = { row, #before - 3 }, to = { row, #before + 1 } } }
    end,
  }, block()),
}, { key = "phd" })

local function images_ready()
  if heading and heading.image and not heading.ready then return false end
  for _, head in pairs(heads) do if not head.cells then return false end end
  local session = sessions[view.buf]
  local info = vim.fn.getwininfo(view.win)[1]
  for _, p in pairs(session and session.imgs or {}) do
    local r = p.opts.range
    if not p._state and not p.img:failed() and r and r[1] <= info.botline and r[3] >= info.topline then return false end
  end
  return true
end

-- iTerm resizes twice in about 230 ms when its background changes, but that only
-- colors the margin. Show the new theme as soon as it is drawn, then change the
-- background behind a frozen screen. Neovim's own syncing would thaw it early.
local release = assert(vim.uv.new_timer())
local function freeze() api.nvim_ui_send("\027[?2026h") end
local function thaw()
  api.nvim__redraw({ flush = true })
  api.nvim_ui_send("\027[?25h\027[?2026l")
end
local function hold_screen()
  -- A second switch has to sit out the resizing from the first.
  local wait, deadline = held and 400 or 30, vim.uv.hrtime() + 600e6
  held, vim.o.termsync = true, false
  freeze()
  local function show()
    if view and not images_ready() and vim.uv.hrtime() < deadline then
      return release:start(10, 0, vim.schedule_wrap(show))
    end
    -- The cursor's colors don't cause a resize, so they can change right away.
    api.nvim_ui_send(("\027]1337;SetColors=curbg=%s\007\027]1337;SetColors=curfg=%s\007"):format(theme.cursor:sub(2), theme.cursor_text:sub(2)))
    thaw()
    freeze()
    if changed then api.nvim_ui_send("\027]1337;" .. profile_command(terminal_settings()) .. "\007") end
    release:start(400, 0, vim.schedule_wrap(function()
      thaw()
      held, vim.o.termsync = false, true
      for _, opts in pairs(deletes) do Snacks.image.terminal.request(opts) end
      deletes = {}
    end))
  end
  release:start(wait, 0, vim.schedule_wrap(show))
end

-- Other views, like the code studio, can borrow the colors, font and keys.
local borrowed = false
local function toggle_theme()
  local name = theme == themes.light and "dark" or "light"
  theme = themes[name]
  vim.fn.writefile({ name }, theme_file)
  if not view and not borrowed then return end
  if changed then hold_screen() end
  apply_colors()
  if view then
    view.opts.backdrop.bg = theme.paper
    clear_heading()
    layout()
    refresh_math()
  end
  api.nvim_exec_autocmds("User", { pattern = "PhdTheme" })
end
package.loaded["phd_writing"] = {
  theme = function() return theme end,
  toggle = toggle_theme,
  show_fences = show_fences,
  trees = near_trees, visible = visible, wrap = wrap,
  look = function(on)
    borrowed = on
    if view then return end
    if on and not saved then apply_colors() end
    if not on then restore_colors() end
    if on then resend_images() end
    if vim.v.vim_did_enter == 0 then terminal(on) else vim.schedule(function() if not view then terminal(borrowed) end end) end
  end,
}

local function sync()
  if view and api.nvim_get_current_win() == view.win then
    if not note() then view:close() return end
    layout()
    if view then view.fresh = nil end
  end
  if not note() then return end
  vim.keymap.set("n", "<leader>ow", toggle, { buffer = true, desc = "Toggle vault writing view" })
  vim.keymap.set("n", "<leader>of", toggle_outline, { buffer = true, desc = "Outline" })
  outline_mouse(api.nvim_get_current_buf())
  vim.keymap.set("n", "<leader>op", edit_properties, { buffer = true, desc = "Edit note properties" })
  vim.keymap.set("n", "<leader>oe", export, { buffer = true, desc = "Export note to PDF" })
  vim.keymap.set("n", "<leader>ol", toggle_theme, { buffer = true, desc = "Toggle light writing view" })
  start()
end

local function on(events, callback)
  api.nvim_create_autocmd(events, { group = group, callback = callback })
end
-- Open before the first redraw. Buffer switches inside Zen still need to
-- wait for Snacks to synchronize the two windows.
api.nvim_create_autocmd("User", {
  group = group, pattern = "ObsidianNoteEnter",
  callback = function(ev)
    if note() then show_fences(ev.buf) end
    if enabled and note() then
      -- Nothing is drawn yet at startup, so change the font right away.
      if vim.v.vim_did_enter == 0 then terminal(true) end
      prepare_images(ev.buf)
    end
    if vim.v.vim_did_enter == 1 then start() end
  end,
})
on("VimEnter", function()
  -- init.lua sets this to the deprecated copy, which builds a warning for
  -- every highlighted word.
  vim.hl = require("vim.hl")
  -- Without a file to open, start on today's note. Cover the empty screen
  -- until it is ready.
  if vim.fn.argc() == 0 and Obsidian and Obsidian.workspace.name == "phd" and #api.nvim_list_uis() > 0
    and vim.fs.relpath(tostring(Obsidian.workspace.root), vim.fn.getcwd())
    and api.nvim_buf_get_name(0) == "" and vim.bo.filetype == "" and vim.fn.line2byte(vim.fn.line("$") + 1) <= 2 then
    local blank = api.nvim_open_win(api.nvim_create_buf(false, true), false, {
      relative = "editor", row = 0, col = 0, width = vim.o.columns, height = vim.o.lines, zindex = 1000, style = "minimal", border = "none",
    })
    vim.wo[blank].winhighlight = "NormalFloat:Normal"
    terminal(true)
    vim.cmd("Obsidian today")
    vim.schedule(function() api.nvim_win_close(blank, true) end)
  end
  sync()
end)
on("ColorScheme", function() color_code(vim.o.background) end)
on({ "BufWinEnter", "WinEnter" }, function(ev)
  local win = api.nvim_get_current_win()
  -- Reopening the current note jumps to the covered window. Go back.
  if ev.event == "WinEnter" and view and view:valid() and win == view.parent_win
    and api.nvim_win_get_buf(win) == view.buf and not view.quitting and not view.closed then
    api.nvim_set_current_win(view.win)
    return repaint(view.win)
  end
  if not view or (win ~= view.win and win ~= view.parent_win) then unfold(win) end
end)
on("BufEnter", vim.schedule_wrap(sync))
on({ "BufModifiedSet", "BufFilePost" }, function(ev)
  if view and view.buf == ev.buf then vim.schedule(draw_heading) end
end)
on({ "CursorMoved", "CursorMovedI", "TextChanged", "TextChangedI" }, function()
  draw_properties(false)
  draw_padding()
  draw_citations()
  if not view or api.nvim_get_current_win() ~= view.win then return end
  if api.nvim_get_mode().mode:sub(1, 1) ~= "i" then return draw_outline() end
  outline.timer:start(150, 0, vim.schedule_wrap(function() draw_outline() end))
end)
on("ModeChanged", function() draw_citations() end)
on("VimLeavePre", function()
  clear_images()
  view = nil
  terminal(false, true)
end)
on("VimSuspend", function() terminal(false, true) end)
on("VimResume", function()
  if view or borrowed then terminal(true) end
  if named then name_tab() end
end)
on({ "VimEnter", "BufEnter", "DirChanged" }, function() if not named then name_tab() end end)
if vim.v.vim_did_enter == 1 then vim.schedule(sync) end
