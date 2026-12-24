#!/bin/zsh
# Keep this open in Terminal while a developer works on MacBridge. Other agents can't reach it. It builds and opens the app when the developer asks,
# and writes what happened to dev.log. It only knows the words below. Close the window to stop it.
#   build · test · install · quit · demo <page> · picture <page> · knock <name> <tool> (asks the installed app, like any agent)
here="${0:A:h:h}"; [[ -f "$here/.local.env" ]] && source "$here/.local.env"; export MACBRIDGE_BUILD="${MACBRIDGE_BUILD:-$here/.build}"
out="$MACBRIDGE_BUILD"; app="$out/MacBridge.app"; mkdir -p "$out/pictures"; cd "$here"
pages=(fresh fresh-team fresh-setup gate picked asking reading shut ask long menu team history waiting setup)
close() { pkill -f "$app/Contents/MacOS/MacBridge demo" ; sleep 0.3 }
show() { open -n -g -a "$app" --args demo "$@" }
# Only one of these at a time.
zmodload zsh/system; : >> "$out/lock"; zsystem flock -t 0 "$out/lock" 2>/dev/null || { print "The workshop is already open in another window."; exit 1 }
"$here/scripts/signing.sh"
print "\nMacBridge workshop is open. You can leave this window alone."; last="$(cat "$out/ask" 2>/dev/null)"; print -n ready > "$out/done"
while sleep 0.5; do
  now="$(cat "$out/ask" 2>/dev/null)"; [[ -z "$now" || "$now" == "$last" ]] && continue
  last="$now"; w=(${=now}); print "$(date +%H:%M:%S)  ${w[2,-1]}"
  { case "$w[2]" in
      build) "$here/scripts/build.sh" ;;
      test) "$here/scripts/build.sh" test ;;
      install) "$here/scripts/build.sh" install ;;
      quit) close; osascript -e 'tell application id "com.inakhiya.macbridge" to quit' ;;
      demo) (( pages[(Ie)$w[3]] )) && { close; show "$w[3]" } ;;
      picture) for p in ${=w[3,-1]}; do (( pages[(Ie)$p] )) || continue; close; rm -f "$out/pictures/$p.png"; show "$p" "$out/pictures/$p.png"; for i in {1..40}; do [[ -s "$out/pictures/$p.png" ]] && break; sleep 0.4; done; ls -la "$out/pictures/$p.png"; done; close ;;
      knock) python3 "$here/scripts/knock.py" /Applications/MacBridge.app "$w[3]" "$w[4]" "$(cat "$out/knock.json" 2>/dev/null || print '{}')" ;;
      *) print "I don't know that word." ;;
    esac; print "exit $?" } > "$out/dev.log" 2>&1
  print -n "$w[1]" > "$out/done"
done
