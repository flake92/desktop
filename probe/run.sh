#!/bin/bash
# Runs every scenario in its own process, without any fix and with the three parts of the fix of the pull request.
probe=$1
fix=observer+popup+force
dialogs="none qdialog-exec msgbox-exec msgbox-noescape-exec msgbox-noescape-qt-exec msgbox-noescape-open sheet openpanel openpanel-sheet nsalert"
list=$(mktemp)
for dialog in $dialogs; do for trigger in external menu inapp; do for f in none $fix; do echo "$dialog $trigger $f"; done; done; done > "$list"
# Before QCoreApplication::exec(). "event" stands for another instance that is started with --quit.
for dialog in startup-native startup-qt; do for trigger in external menu event; do for f in none $fix; do echo "$dialog $trigger $f"; done; done; done >> "$list"
xargs -P 3 -L 1 "$probe" < "$list" 2>/dev/null | sort > results.txt
# The popup needs clicks, so these run one after another.
for dialog in $dialogs; do for f in none $fix; do echo "$dialog popup $f" >> "$list"; "$probe" "$dialog" popup "$f" 2>/dev/null; done; done >> results.txt
cat results.txt
echo "scenarios: $(wc -l < "$list"), results: $(grep -c RESULT results.txt), still running without the fix: $(grep ' none ' results.txt | grep -c BLOCKED), with the fix: $(grep observer results.txt | grep -c BLOCKED)"
