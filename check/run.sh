#!/bin/bash
# Usage: run.sh <Nextcloud.app> <output directory>     (for a test machine: it deletes the settings of the client)
# Starts a second instance with --quit while the first one shows a dialog and reports how long the first one takes to end.
set -u
[ -n "${GITHUB_ACTIONS:-}" ] || { echo 'only for a test machine'; exit 1; }
app=$1; out=$2; here=$(cd "$(dirname "$0")" && pwd); mkdir -p "$out"; out=$(cd "$out" && pwd)
exe="$app/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$app/Contents/Info.plist")"
clang -fobjc-arc -framework AppKit -framework ApplicationServices -o "$out/helper" "$here/helper.m" || exit 1
# On a fresh machine the icon service of macOS can block the client, so load the icons of the dialogs once before.
"$out/helper" icons 1 & icons=$!
for _ in $(seq 90); do kill -0 $icons 2>/dev/null || break; sleep 1; done
kill -9 $icons 2>/dev/null && { killall iconservicesagent 2>/dev/null; sleep 3; }
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$out/key.pem" -out "$out/cert.pem" -days 30 -subj /CN=localhost 2>/dev/null
python3 "$here/server.py" "$out/cert.pem" "$out/key.pem" 2> "$out/server.log" & server=$!

quit_with_second_instance() { # <name> <folder with the settings>
  open -na "$app" --args --logfile "$out/$1.log" --logdebug --logflush --confdir "$2"
  for _ in $(seq 40); do pid=$(pgrep -f "$exe" | head -1); [ -n "$pid" ] && break; sleep 0.5; done
  for _ in $(seq 40); do "$out/helper" windows "$pid" | grep -qE 'layer=[08] ' && break; sleep 0.5; done
  sleep 3; echo; echo "=== $1, pid ${pid:-none}"; "$out/helper" windows "$pid"; screencapture -x "$out/$1.png"
  local begin; begin=$(python3 -c 'import time; print(time.time())')
  "$exe" --quit --confdir "$2" > "$out/$1-second.txt" 2>&1 & local second=$!
  for _ in $(seq 450); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
  local took; took=$(python3 -c "import time; print('%.1f' % (time.time() - $begin))")
  if kill -0 "$pid" 2>/dev/null; then echo "RESULT [$1] still running after $took s"; screencapture -x "$out/$1-still-running.png"; kill -9 "$pid"; else echo "RESULT [$1] ended after $took s"; fi
  kill $second 2>/dev/null
  grep -hE 'another instance|Quit requested|refused to close|Ending the process|chose to quit' "$out/$1.log" | sed 's/^/    /' | cut -c1-230
  sleep 1
}

none=$out/settings-none; mkdir -p "$none"
printf '[Accounts]\nversion=13\n0\\version=13\n0\\url=https://localhost:9\n0\\authType=webflow\n0\\webflow_user=alice\n0\\dav_user=alice\n0\\displayName=alice\n' > "$none/nextcloud.cfg"
certificate=$out/settings-certificate; mkdir -p "$certificate"; sed 's/:9$/:8443/' "$none/nextcloud.cfg" > "$certificate/nextcloud.cfg"
import=$out/settings-import; mkdir -p "$import"
printf '[General]\nclientVersion=2.11.0\n[Accounts]\n0\\url=https://cloud.example.com\n0\\displayName=alice\n' > "$import/owncloud.cfg"
rm -rf "$HOME/Library/Preferences/Nextcloud" # The client moves these settings to an empty --confdir.

quit_with_second_instance no-dialog "$none"
quit_with_second_instance certificate "$certificate"
quit_with_second_instance import "$import"
echo "    settings afterwards:"; sed 's/^/      /' "$import/nextcloud.cfg" 2>/dev/null
kill $server; rm -f "$out/key.pem" "$out/helper"
