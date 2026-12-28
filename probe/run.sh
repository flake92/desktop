#!/bin/bash
# Runs every scenario in its own process; scenarios end by themselves after at most 8 seconds.
probe=$1
old="qdialog-exec msgbox-exec msgbox-noescape-exec msgbox-noescape-open sheet"
new="openpanel openpanel-sheet nsalert"
list=$(mktemp)
for dialog in none $old $new; do
  for trigger in external menu inapp; do
    echo "$dialog $trigger subclass+force"
    case " $new " in *" $dialog "*) echo "$dialog $trigger none"; echo "$dialog $trigger getter+force";; esac
  done
done > "$list"
xargs -P 4 -L 1 "$probe" < "$list" 2>/dev/null | sort > results.txt
for dialog in $old $new; do
  for fix in none subclass+force subclass+popup+force; do "$probe" "$dialog" popup "$fix" 2>/dev/null; done
done >> results.txt
cat results.txt
echo "scenarios: $(($(wc -l < "$list") + 24)), results: $(grep -c RESULT results.txt)"
