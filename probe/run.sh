#!/bin/bash
# Runs every scenario in its own process; scenarios end by themselves after at most 8 seconds.
probe=$1
dialogs="qdialog-exec msgbox-exec msgbox-noescape-exec msgbox-open msgbox-noescape-open sheet"
list=$(mktemp)
for dialog in none $dialogs; do
  for trigger in inapp external menu event; do echo "$dialog $trigger none"; done
done > "$list"
for dialog in $dialogs; do
  echo "$dialog inapp flag"
  for trigger in inapp external menu; do
    echo "$dialog $trigger getter"
    echo "$dialog $trigger getter+force"
  done
done >> "$list"
xargs -P 4 -L 1 "$probe" < "$list" 2>/dev/null | sort > results.txt
for dialog in none qdialog-exec msgbox-exec msgbox-noescape-open sheet; do
  for fix in none getter getter+popup+force; do "$probe" "$dialog" popup "$fix" 2>/dev/null; done
done >> results.txt
cat results.txt
echo "scenarios: $(($(wc -l < "$list") + 15)), results: $(grep -c RESULT results.txt)"
