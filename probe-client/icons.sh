#!/bin/bash
# Usage: icons.sh <Nextcloud.app>
# On a fresh machine the icon service of macOS can block the client, so load the icons of the dialogs once before.
clang -fobjc-arc -framework AppKit -framework ApplicationServices -o "$RUNNER_TEMP/icons" "$(dirname "$0")/helper.m" || exit 1
SECONDS=0; "$RUNNER_TEMP/icons" icons "$1" & icons=$!
while kill -0 $icons 2>/dev/null && [ $SECONDS -lt 90 ]; do sleep 1; done
if kill -9 $icons 2>/dev/null; then echo 'the icon service does not answer, restarting it'; killall iconservicesagent 2>/dev/null; sleep 3; else echo "icons loaded within $SECONDS s"; fi
