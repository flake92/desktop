#!/bin/bash
# Usage: verify.sh <Nextcloud.app> <output directory>
# Asks the client to quit without and with an open dialog and reports how long it takes.
set -u
app=$1; out=$2; here=$(cd "$(dirname "$0")" && pwd); mkdir -p "$out"; out=$(cd "$out" && pwd)
id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")
exe=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$app/Contents/Info.plist")
echo "client: $id $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist") on macOS $(sw_vers -productVersion)"
clang -fobjc-arc -framework AppKit -framework ApplicationServices -o "$out/helper" "$here/helper.m"
helper=$out/helper
if codesign -d --entitlements - "$app" 2>/dev/null | grep -q app-sandbox; then data="$HOME/Library/Containers/$id/Data"; else data=$HOME; fi
echo "data: $data"; mkdir -p "$data/tmp"
[ -n "${GITHUB_ACTIONS:-}" ] && find "$data/Library" -name nextcloud.cfg -delete 2>/dev/null # settings of an earlier run on the test machine

client_pid() { pgrep -f "$app/Contents/MacOS/$exe" | head -1; }
start() { # <name> [option...]
  local name=$1; shift
  open -na "$app" --args --logfile "$data/tmp/$name.log" --logdebug --logflush "$@"
  for _ in $(seq 40); do pid=$(client_pid); [ -n "$pid" ] && break; sleep 0.5; done
  echo "[$name] started, pid ${pid:-none}"
}
wait_for_end() { # <name> <begin>
  while kill -0 "$pid" 2>/dev/null && [ $((SECONDS - $2)) -lt 20 ]; do sleep 0.2; done
  if kill -0 "$pid" 2>/dev/null; then
    echo "RESULT [$1] STILL RUNNING $((SECONDS - $2)) s after the quit request" | tee -a "$out/results.txt"
    sample "$pid" 1 -file "$out/$1.sample.txt" > /dev/null 2>&1
    screencapture -x "$out/$1-still-running.png"; kill -9 "$pid"; sleep 1
  else
    echo "RESULT [$1] quit within $((SECONDS - $2)) s" | tee -a "$out/results.txt"
  fi
  cp "$data/tmp/$1.log" "$out/$1.log" 2>/dev/null
  grep -hE 'Quit requested|refused to close|Ending the process|chose to quit' "$out/$1.log" | sed 's/^/    /' | cut -c1-230
}
quit_by_system() { local begin=$SECONDS; "$helper" terminate "$pid"; wait_for_end "$1" $begin; }

# On a fresh machine the icon service of macOS can block the client, so load the icons of the dialogs once before.
begin=$SECONDS; "$helper" icons 1 & icons=$!
while kill -0 $icons 2>/dev/null && [ $((SECONDS - begin)) -lt 90 ]; do sleep 1; done
if kill -0 $icons 2>/dev/null; then echo 'the icon service does not answer, restarting it'; kill -9 $icons; killall iconservicesagent 2>/dev/null; sleep 3; else echo "icons loaded within $((SECONDS - begin)) s"; fi

echo; echo '=== 1. no dialog'
start control; sleep 12; "$helper" windows "$pid"; screencapture -x "$out/control.png"
quit_by_system control

echo; echo '=== 2. certificate dialog, quit request of the system (Dock, logging out)'
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$out/key.pem" -out "$out/cert.pem" -days 30 -subj /CN=localhost 2>/dev/null
python3 "$here/server.py" "$out/cert.pem" "$out/key.pem" 2> "$out/server.log" & server=$!
config=$(find "$data/Library" -name nextcloud.cfg 2>/dev/null | head -1)
[ -n "$config" ] || { config="$data/Library/Preferences/Nextcloud/nextcloud.cfg"; mkdir -p "$(dirname "$config")"; }
echo "config: $config"
certificate_config() {
  cat > "$config" <<CFG
[Accounts]
version=13
0\\version=13
0\\url=https://localhost:8443
0\\authType=webflow
0\\webflow_user=alice
0\\dav_user=alice
0\\displayName=alice
CFG
}
wait_for_certificate_dialog() {
  for _ in $(seq 30); do sleep 1; "$helper" windows "$pid" | grep -qE 'layer=[08] ' && break; done
  "$helper" windows "$pid"
}
certificate_config; start certificate; wait_for_certificate_dialog; screencapture -x "$out/certificate.png"
quit_by_system certificate

echo; echo '=== 3. certificate dialog, "Quit" in the tray popup'
popup() { # <name>
  start "$1"
  case $1 in popup-without-dialog*) sleep 8 ;; *) wait_for_certificate_dialog ;; esac
  if ! place=$("$helper" statusitem "$pid"); then
    echo "RESULT [$1] NOT TESTED: the menu bar item was not found" | tee -a "$out/results.txt"; screencapture -x "$out/$1-not-found.png"; kill -9 "$pid"; return
  fi
  open -a Finder "$HOME"; sleep 1.5 # The client normally runs in the background.
  "$helper" click $place; sleep 2; screencapture -x "$out/$1.png"; "$helper" windows "$pid"
  # The row is 26 points high and followed by 8 points of padding.
  row=$("$helper" windows "$pid" | sed -nE 's/^window layer=101 x=(-?[0-9]+) y=(-?[0-9]+) width=([0-9]+) height=([0-9]+).*/\1 \2 \3 \4/p' | head -1 | awk '{print $1 + 60, $2 + $4 - 21}')
  if [ -z "$row" ]; then echo "RESULT [$1] NOT TESTED: the popup did not open" | tee -a "$out/results.txt"; kill -9 "$pid"; return; fi
  for click in 1 2 3; do
    "$helper" click $row; begin=$SECONDS
    while kill -0 "$pid" 2>/dev/null && [ $((SECONDS - begin)) -lt 5 ]; do sleep 0.2; done
    kill -0 "$pid" 2>/dev/null || break
  done
  screencapture -x "$out/$1-clicked.png"
  if kill -0 "$pid" 2>/dev/null; then
    echo "RESULT [$1] STILL RUNNING after 3 clicks on \"Quit\"" | tee -a "$out/results.txt"; kill -9 "$pid"; sleep 1
  else
    echo "RESULT [$1] quit after click $click on \"Quit\"" | tee -a "$out/results.txt"
  fi
  cp "$data/tmp/$1.log" "$out/$1.log" 2>/dev/null
}
for round in 1 2 3; do
  certificate_config; sed -i '' 's/:8443/:9/' "$config"; popup popup-without-dialog-$round
  certificate_config; popup popup-$round
done
kill $server

echo; echo '=== 4. question of the legacy import during start-up, twice'
# The client moves the settings from the usual place to the folder of --confdir when that folder has none.
[ -n "${GITHUB_ACTIONS:-}" ] && rm -rf "$(dirname "$config")"
confdir="$data/tmp/legacy"; rm -rf "$confdir"; mkdir -p "$confdir"
cat > "$confdir/owncloud.cfg" <<CFG
[General]
clientVersion=2.11.0
[Accounts]
0\\url=https://cloud.example.com
0\\displayName=alice
CFG
for round in import-first import-second; do
  start $round --confdir "$confdir"; sleep 8; "$helper" windows "$pid"; screencapture -x "$out/$round.png"
  quit_by_system $round
  echo "    settings afterwards:"; sed 's/^/      /' "$confdir/nextcloud.cfg" 2>/dev/null
done
rm -f "$out/key.pem" "$out/helper"
