#!/bin/zsh
# Zips Extension/Chrome for the Chrome Web Store: build/chrome-web-store/SidekickSidebarBridge-<version>.zip.
# The store rejects a manifest with "key" (that field only pins the id of the unpacked development build), so the
# zip's manifest leaves it out. Nothing is uploaded.
set -euo pipefail
cd "$(dirname "$0")/.."
VER=$(plutil -extract version raw Extension/Chrome/manifest.json)
OUT=$PWD/build/chrome-web-store; TMP=$OUT/SidekickSidebarBridge; ZIP=$OUT/SidekickSidebarBridge-$VER.zip
rm -rf "$TMP" "$ZIP"; mkdir -p "$TMP"
rsync -a --exclude .DS_Store Extension/Chrome/ "$TMP/"
python3 -I -c 'import json,sys; p=sys.argv[1]; m=json.load(open(p)); m.pop("key",None); open(p,"w").write(json.dumps(m,indent=2)+"\n")' "$TMP/manifest.json"
grep -q '"key"' "$TMP/manifest.json" && { echo "FAIL: key still in the manifest"; exit 1; }
(cd "$TMP" && zip -qrX "$ZIP" .)
rm -rf "$TMP"
unzip -l "$ZIP" | tail -n +4 | sed '$d' | sed '$d'
echo "$ZIP"
