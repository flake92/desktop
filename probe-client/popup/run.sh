#!/bin/bash
# Usage: run.sh <Nextcloud.app> <output directory> [windows]     (for a test machine: it deletes the settings of the client)
# With "windows" it only looks at the windows, the Dock icon and the menu bar.
# The client normally runs in the background, so Finder is made the active application before the clicks.
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo 'only for a test machine'; exit 1; }
app=$1; out=$2; part=${3:-all}; here=$(cd "$(dirname "$0")" && pwd); mkdir -p "$out"; out=$(cd "$out" && pwd)
exe=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$app/Contents/Info.plist")
clang -fobjc-arc -framework AppKit -framework ApplicationServices -o "$out/helper" "$here/helper.m" || exit 1
clang -fobjc-arc -dynamiclib -framework AppKit -o "$out/spy.dylib" "$here/spy.m" || exit 1
helper=$out/helper
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$out/key.pem" -out "$out/cert.pem" -days 30 -subj /CN=localhost 2>/dev/null
python3 "$here/server.py" "$out/cert.pem" "$out/key.pem" 2> "$out/server.log" & server=$!
settings="$HOME/Library/Preferences/Nextcloud"
offline=9 certificate=8443

start() { # <name> <change> <port of the account>
  rm -rf "$settings"; mkdir -p "$settings"
  printf '[Accounts]\nversion=13\n0\\version=13\n0\\url=https://localhost:%s\n0\\authType=webflow\n0\\webflow_user=alice\n0\\dav_user=alice\n0\\displayName=alice\n' "$3" > "$settings/nextcloud.cfg"
  if [ "$2" = old ]; then open -na "$app" --env PROBE_OLD_PANEL=1 --args --logfile "$out/$1.log" --logdebug --logflush
  elif [ "$2" = - ]; then open -na "$app" --args --logfile "$out/$1.log" --logdebug --logflush
  else open -na "$app" --env DYLD_INSERT_LIBRARIES="$out/spy.dylib" --env SPY_LOG="$out/$1.spy.txt" --env SPY_FIX="$2" --args --logfile "$out/$1.log" --logdebug --logflush; fi
  for _ in $(seq 40); do pid=$(pgrep -f "$app/Contents/MacOS/$exe" | head -1); [ -n "$pid" ] && break; sleep 0.5; done
  for _ in $(seq 60); do "$helper" statusitem "$pid" > /dev/null 2>&1 && break; sleep 0.5; done
  [ "$3" = "$certificate" ] && for _ in $(seq 40); do "$helper" windows "$pid" | grep -q 'layer=8 ' && break; sleep 0.5; done
  sleep 1; echo; echo "=== $1 (change: $2), pid ${pid:-none}"
  "$helper" statusitem "$pid" > "$out/statusitem.txt" 2>&1 || { echo "    the menu bar item cannot be read:"; sed 's/^/      /' "$out/statusitem.txt"; "$helper" windows "$pid" | sed 's/^/      /'; }
}
background() { open -a Finder "$HOME"; sleep 1.5; }
state() { echo "    $1: $("$helper" app "$pid")"; }
settle() { local end=$((SECONDS + 40)); until "$helper" statusitem "$pid" > /dev/null 2>&1; do [ $SECONDS -lt $end ] || { echo "    the client does not answer"; return; }; sleep 0.5; done; sleep 2; }
alive() { kill -0 "$pid" 2>/dev/null; }
stop() { alive && kill -9 "$pid"; sleep 1; }
gone() { for _ in $(seq "$1"); do alive || return 0; sleep 0.5; done; return 1; }
open_popup() {
  local place; place=$("$helper" statusitem "$pid" 2>/dev/null) || { echo "RESULT no menu bar item"; return 1; }
  "$helper" click $place > /dev/null; sleep 1.5
  popup=$("$helper" windows "$pid" | sed -nE 's/^window layer=101 x=(-?[0-9]+) y=(-?[0-9]+) width=([0-9]+) height=([0-9]+).*/\1 \2 \3 \4/p' | head -1)
  [ -n "$popup" ] || { echo "RESULT the popup did not open"; return 1; }
}
account() { echo "$popup" | awk '{print $1 + 60, $2 + 28}'; }
row() { echo "$popup" | awk -v up="$1" '{print $1 + 60, $2 + $4 - up}'; } # 21: Quit, 47: Settings

quit() { # <name> <change> <port> <background|active>
  start "$1" "$2" "$3"; [ "$4" = background ] && background
  state "before the click on the icon"
  if open_popup; then
    state "popup open"; screencapture -x "$out/$1-popup.png"
    for click in 1 2 3; do
      "$helper" click $(row 21) > /dev/null
      if gone 6; then echo "RESULT [$1] quit after click $click on \"Quit\""; break; fi
      echo "RESULT [$1] still running 3 s after click $click on \"Quit\""
    done
  fi
  stop; [ -f "$out/$1.spy.txt" ] && sed 's/^/    /' "$out/$1.spy.txt"
}

window_from_popup() { # <row or account> <number of windows afterwards>
  open_popup || return
  for click in 1 2 3; do
    "$helper" click $([ "$1" = account ] && account || row "$1") > /dev/null; local end=$((SECONDS + 8))
    while [ $SECONDS -lt $end ]; do sleep 0.5; [ "$("$helper" windows "$pid" | grep -c 'layer=0 ')" -ge "$2" ] && { echo "    the window opened with click $click"; settle; return; }; done
  done
  echo "    the window did not open"
}

if [ "$part" = all ]; then
quit background-first none $offline background
quit background-plain - $offline background
quit background-again none $offline background
quit background-firstmouse firstmouse $offline background
quit background-panel panel $offline background
quit background-panelonly panelonly $offline background
quit background-activate activate $offline background
quit active none $offline active
fi

two_windows() { # <name> <change>
  start "$1" "$2" $offline; background; state "no window"
  window_from_popup 47 1; state "settings open"; "$helper" buttons "$pid" 2>/dev/null | sed 's/^/    /'; screencapture -x "$out/$1-settings.png"
  window_from_popup account 2; state "settings and activities open"; "$helper" buttons "$pid" 2>/dev/null | sed 's/^/    /'; screencapture -x "$out/$1-both.png"
  local place; place=$("$helper" button "$pid" Settings AXCloseButton 2>/dev/null); "$helper" click ${place:-0 0} > /dev/null; sleep 2
  echo "RESULT [$1] one of two windows closed: $("$helper" app "$pid")"; "$helper" windows "$pid" | sed 's/^/    /'; screencapture -x "$out/$1-one-closed.png"
  stop; [ -f "$out/$1.spy.txt" ] && sed 's/^/    /' "$out/$1.spy.txt" | grep -v ' gets ' | head -40
}
if [ "$part" = all ]; then for fix in none panel panelonly; do two_windows "windows-$fix" $fix; done; else two_windows windows -; fi

toggle() { # <name> <change>
  start "$1" "$2" $offline; background
  local place seen=""; place=$("$helper" statusitem "$pid" 2>/dev/null)
  for _ in 1 2 3 4; do
    "$helper" click ${place:-0 0} > /dev/null; sleep 1.5
    "$helper" windows "$pid" | grep -q 'layer=101 ' && seen="$seen open" || seen="$seen closed"
  done
  echo "RESULT [$1] popup after each of four clicks on the icon:$seen"
  [ "${seen##* }" = open ] || { "$helper" click ${place:-0 0} > /dev/null; sleep 1.5; }
  "$helper" click 300 700 > /dev/null; sleep 1.5 # another application or the desktop
  "$helper" windows "$pid" | grep -q 'layer=101 ' && seen=open || seen=closed
  echo "RESULT [$1] popup after a click next to it: $seen"
  background; "$helper" click ${place:-0 0} > /dev/null; sleep 1.5; "$helper" key 53; sleep 1.5
  "$helper" windows "$pid" | grep -q 'layer=101 ' && seen=open || seen=closed
  echo "RESULT [$1] popup after the Escape key: $seen, $("$helper" app "$pid")"; stop
}
if [ "$part" = all ]; then for fix in none panel panelonly; do toggle "toggle-$fix" $fix; done; else toggle toggle -; fi

confdir=$out/question-settings; rm -rf "$settings"; mkdir -p "$confdir"
printf '[General]\nclientVersion=2.11.0\n[Accounts]\n0\\url=https://cloud.example.com\n0\\displayName=alice\n' > "$confdir/owncloud.cfg"
open -na "$app" --args --logfile "$out/question.log" --logdebug --logflush --confdir "$confdir"; sleep 8
pid=$(pgrep -f "$app/Contents/MacOS/$exe" | head -1); echo; echo "=== question at start-up, pid ${pid:-none}"
"$helper" windows "$pid" | sed 's/^/    /'; echo "RESULT [question] $("$helper" app "$pid")"; "$helper" buttons "$pid" 2>/dev/null | sed 's/^/    /'; screencapture -x "$out/question.png"; stop

settings_question() { # <name> <red button|Escape>
  confdir=$out/$1-settings; mkdir -p "$confdir"; local bounds="" x y rest
  printf '[General]\nclientVersion=99.0.0\nshowConfigBackupWarning=true\nlaunchOnSystemStartup=false\n' > "$confdir/nextcloud.cfg"
  open -na "$app" --args --logfile "$out/$1.log" --logdebug --logflush --confdir "$confdir"
  for _ in $(seq 60); do
    pid=$(pgrep -f "$app/Contents/MacOS/$exe" | head -1)
    [ -n "$pid" ] && bounds=$("$helper" windows "$pid" | sed -nE 's/^window layer=[08] x=(-?[0-9]+) y=(-?[0-9]+) width=[0-9]+ height=([0-9]{3,}).*/\1 \2 \3/p' | head -1)
    [ -n "$bounds" ] && break; sleep 0.5
  done
  sleep 2; echo; echo "=== $1 ($2), pid ${pid:-none}"; "$helper" windows "$pid" | sed 's/^/    /'; "$helper" buttons "$pid" 2>/dev/null | sed 's/^/    /'; screencapture -x "$out/$1.png"
  if [ -z "$bounds" ]; then echo "RESULT [$1] the question did not open"; stop; return; fi
  read -r x y rest <<< "$bounds"
  if [ "$2" = Escape ]; then "$helper" key 53; else "$helper" click $((x + 15)) $((y + 15)) > /dev/null; fi
  if gone 24; then echo "RESULT [$1] $2: the client has quit"; else echo "RESULT [$1] $2: the client is STILL OPEN after 12 s"; screencapture -x "$out/$1-still-open.png"; fi
  grep -aE 'Quitting because|Quit requested|Version changed' "$out/$1.log" | cut -c1-200 | sed 's/^/    /'; stop
}
settings_question settings-question-close 'red button'
settings_question settings-question-escape Escape

start certificate - $certificate; settle; state "certificate dialog open"; "$helper" buttons "$pid" 2>/dev/null | sed 's/^/    /'; screencapture -x "$out/certificate.png"
background; echo "RESULT [certificate] in the background: $("$helper" app "$pid")"; echo "    windows from front to back:"; "$helper" order 0 | sed 's/^/      /'; screencapture -x "$out/certificate-background.png"
if place=$("$helper" dockitem "$(pgrep -x Dock)" Nextcloud 2>/dev/null); then
  "$helper" click $place > /dev/null; sleep 2; echo "RESULT [certificate] after a click on the Dock icon: $("$helper" app "$pid")"; "$helper" order 0 | sed 's/^/      /'; screencapture -x "$out/certificate-dock-clicked.png"
else echo "RESULT [certificate] no icon in the Dock"; fi
stop
start certificate-command-q - $certificate; settle; state "certificate dialog open"; "$helper" key 12 command
if gone 24; then echo "RESULT [certificate-command-q] Command and Q: the client has quit"; else echo "RESULT [certificate-command-q] Command and Q: the client is STILL OPEN after 12 s"; screencapture -x "$out/certificate-command-q.png"; fi
grep -aE 'Quit requested|refused to close|Ending the process' "$out/certificate-command-q.log" | cut -c1-200 | sed 's/^/    /'; stop
[ "$part" = all ] && for fix in none panel panelonly; do quit "certificate-$fix" $fix $certificate background; done
kill $server; rm -f "$out/key.pem" "$out/helper" "$out/spy.dylib" "$out/statusitem.txt"
