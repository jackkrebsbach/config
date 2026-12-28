-- Tile a PDF to the right of this terminal in AeroSpace and stay in the
-- note. The one shown before it moves to workspace P.
local beside = [=[
# aerospace waits for input on an open pipe.
exec </dev/null
ws=$(aerospace list-workspaces --focused)
term=$(aerospace list-windows --focused --format '%{window-id}')
stem=${${1:t}:r}
open -g -a Preview "$1"
for i in {1..60}; do
  while IFS='|' read -r id at title; do
    [[ $title == "$stem"* ]] && found=$id from=$at
  done < <(aerospace list-windows --monitor all --app-bundle-id com.apple.Preview --format '%{window-id}|%{workspace}|%{window-title}')
  [[ -n $found ]] && break
  sleep 0.05
done
[[ -n $found ]] || exit 1
[[ -n $2 && $2 != $found ]] && aerospace move-node-to-workspace --window-id $2 P
[[ $from != $ws ]] && aerospace move-node-to-workspace --window-id $found $ws
aerospace layout --window-id $found tiling
aerospace layout --window-id $found h_tiles
[[ $2 != $found ]] && aerospace balance-sizes --workspace $ws
aerospace focus --window-id $term
print -n $found
]=]
local shown
return function(path)
  vim.system({ "/bin/zsh", "-c", beside, "pdf", path, shown }, { text = true, timeout = 8000 }, vim.schedule_wrap(function(result)
    shown = result.stdout:match("^%d+$") or shown
    if result.code ~= 0 then
      vim.notify("Couldn't place " .. vim.fs.basename(path) .. " beside the note. " .. result.stderr, vim.log.levels.WARN)
    end
  end))
end
