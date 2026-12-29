#!/bin/bash
# Compiles the icon of the client. Some of GitHub's machines cannot do it, so the icon then comes from an earlier build.
"$REAL_ACTOOL" "$@" && exit 0
while [ $# -gt 0 ]; do case $1 in --compile) out=$2 ;; --output-partial-info-plist) plist=$2 ;; esac; shift; done
echo "using the icon of an earlier build for $out"
find "$ICON_FALLBACK" -name Assets.car -path '*/Contents/Resources/*' | head -1 | xargs -I{} cp {} "$out/Assets.car"
find "$ICON_FALLBACK" -name '*.icns' -path '*/Contents/Resources/*' | head -1 | xargs -I{} cp {} "$out/AppIcon.icns"
[ -s "$plist" ] || echo '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict/></plist>' > "$plist"
[ -s "$out/Assets.car" ] && [ -s "$out/AppIcon.icns" ]
