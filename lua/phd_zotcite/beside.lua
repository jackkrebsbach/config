-- Show a PDF or a Zotero web address in an iTerm browser pane to the right and stay in the note.
-- Asking for the same paper again moves into its pane. No path closes it.
local script = [=[
it2=/Applications/iTerm.app/Contents/Resources/utilities/it2
pdf=$1 copy=$2 old=$3 again=$4
if [[ -n $old ]] && $it2 session list | grep -q "^$old"; then
  if [[ -n $again ]]; then
    [[ $again == keep ]] || $it2 session focus $old >/dev/null
    print -n $old
    exit
  fi
  $it2 session close -f -s $old >/dev/null
fi
[[ -n $pdf ]] || exit 0
# Each profile opens one fixed file. A clone takes no extra space.
if [[ $pdf == http*://* ]]; then
  profile="Zotero reader"
  [[ $(< $5) == light ]] && paper=white || paper=#1c1c1c
  print -r -- "<html style='background: $paper'><script>location.replace('$pdf')</script>" > "${copy:r}.html"
else
  profile=Paper
  cp -cf "$pdf" "$copy" || exit 1
fi
new=$($it2 session split -v -s ${ITERM_SESSION_ID#*:} -p "$profile" | grep -oE '[0-9A-F-]{36}') || exit 1
$it2 session focus ${ITERM_SESSION_ID#*:} >/dev/null
print -n $new
]=]
return function(path, opts)
  local shown = vim.g.phd_pane or {}
  local again = path and shown.path == path and opts and (opts.keep and "keep" or opts.focus and "again") or ""
  local copy = vim.fn.stdpath("cache") .. "/phd-paper.pdf"
  vim.system({ "/bin/zsh", "-c", script, "pdf", path or "", copy, shown.id or "", again, vim.fn.stdpath("state") .. "/phd-writing-theme" }, { text = true }, vim.schedule_wrap(function(result)
    if result.code ~= 0 then
      return vim.notify("Couldn't open " .. vim.fs.basename(path) .. " in iTerm. " .. result.stderr, vim.log.levels.WARN)
    end
    vim.g.phd_pane = { id = result.stdout, path = path }
  end))
end
