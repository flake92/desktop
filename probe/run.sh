#!/bin/bash
# Runs every scenario in its own process, without any fix and with the three parts of the fix of the pull request.
probe=$1
dialogs="none qdialog-exec msgbox-exec msgbox-noescape-exec msgbox-noescape-open sheet openpanel openpanel-sheet nsalert"
list=$(mktemp)
for dialog in $dialogs; do for trigger in external menu inapp; do for fix in none getter+popup+force; do echo "$dialog $trigger $fix"; done; done; done > "$list"
xargs -P 3 -L 1 "$probe" < "$list" 2>/dev/null | sort > results.txt
for dialog in $dialogs; do for fix in none getter+popup+force; do "$probe" "$dialog" popup "$fix" 2>/dev/null; done; done >> results.txt
cat results.txt
echo "scenarios: $(($(wc -l < "$list") + 18)), results: $(grep -c RESULT results.txt), still running with the fix: $(grep getter results.txt | grep -c BLOCKED)"
