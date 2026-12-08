#!/bin/zsh
# Release build for Sidekick Sidebar, run on the maintainer's Mac. The Keychain holds every secret (Developer ID,
# the notarytool profile, Sparkle's EdDSA update key); this script never asks for, prints or stores one.
#   1. clean build from a snapshot of the source (git archive HEAD), tests, RELEASE=1 make-app.sh
#   2. make-app.sh signs inside out (Sparkle's helpers, the framework, sidebar-host, then the app) with Developer ID,
#      hardened runtime and a secure timestamp; verify the signature, timestamps and entitlements
#   3. notarize the app (notarytool --keychain-profile), staple it
#   4. DMG with a drag-to-Applications background (release/dmg/background.svg, dmgbuild), sign, notarize, staple
#   5. SHA-256 next to the DMG, and the Sparkle appcast (generate_appcast signs the DMG with the EdDSA key)
# Usage: scripts/release.sh [--dry-run]     DRY_RUN=1 also works. Dry run = everything except notarize + staple.
# Env: NOTARY_PROFILE (default mac-apps-notary), SIGN_ID (default: first Developer ID Application), SKIP_TESTS=1,
#      DOWNLOAD_PREFIX (where the DMG will be served; default https://sidekick.howappsrun.com/downloads/).
# Output: build/release/ (Sidekick Sidebar.app, SidekickSidebar-<version>.dmg, .sha256, appcast.xml, notary logs).
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
NAME="Sidekick Sidebar"; FILE=SidekickSidebar
DRY=0; [[ "${1:-}" == --dry-run || "${DRY_RUN:-0}" == 1 ]] && DRY=1
PROFILE=${NOTARY_PROFILE:-mac-apps-notary}
PREFIX=${DOWNLOAD_PREFIX:-https://sidekick.howappsrun.com/downloads/}
VER=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
BUILDNO=$(plutil -extract CFBundleVersion raw Resources/Info.plist)
OUT=$PWD/build/release; SRC=$OUT/src; APP="$OUT/$NAME.app"; DMG=$OUT/$FILE-$VER.dmg
step() { print -P "\n%F{cyan}== $1%f"; }
die() { print -P "%F{red}FAIL%f $1"; exit 1; }
warn() { (( DRY )) && print -P "%F{yellow}WARN%f $1 (dry run: continuing)" || die "$1"; }

step "preflight ($NAME $VER ($BUILDNO), $( ((DRY)) && echo dry run || echo release))"
ID="${SIGN_ID:-$(security find-identity -v -p codesigning | sed -nE 's/.*"(Developer ID Application: [^"]+)".*/\1/p' | head -n1)}"
[[ -n "$ID" ]] || die "no Developer ID Application certificate in the Keychain (Xcode › Settings › Accounts › Manage Certificates)"
echo "signing identity: ${ID%% \(*} (team ${${ID##*\(}%\)})"
STORE_CMD="xcrun notarytool store-credentials \"$PROFILE\" --apple-id \"<your Apple ID email>\" --team-id ${${ID##*\(}%\)}"
if (( DRY )); then
  echo "notary profile \"$PROFILE\": not checked in a dry run (checking contacts Apple). One-time setup if you haven't:"
  echo "  $STORE_CMD"
elif ! xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1; then
  die "no notarytool Keychain profile \"$PROFILE\". Create it once (it asks for an app-specific password from account.apple.com and stores it in your Keychain; nothing is saved in this repo):
  $STORE_CMD"
fi
grep -q "^## \[$VER\]" CHANGELOG.md 2>/dev/null || warn "CHANGELOG.md has no '## [$VER]' entry: bump Info.plist or the changelog so they match"
[[ "$(plutil -extract version raw Extension/Chrome/manifest.json)" == "$VER" ]] || echo "note: the Chrome extension is version $(plutil -extract version raw Extension/Chrome/manifest.json) (released separately)"
git rev-parse --git-dir >/dev/null 2>&1 || die "not a git repo: the build is made from git archive HEAD"
[[ -z "$(git status --porcelain)" ]] || warn "git tree not clean (the build uses HEAD, not your uncommitted changes)"
git describe --exact-match --tags HEAD 2>/dev/null | grep -x >/dev/null "v$VER" || warn "HEAD is not tagged v$VER"
echo "$(xcodebuild -version | tr '\n' ' ') · $(swift --version 2>&1 | head -1)"

step "clean snapshot → $SRC"
rm -rf "$OUT"; mkdir -p "$SRC"
git archive HEAD | tar -x -C "$SRC"

if [[ "${SKIP_TESTS:-0}" != 1 ]]; then step "tests"; (cd "$SRC" && swift test 2>&1 | tail -3); fi

step "release build + signature (make-app.sh: universal, Developer ID, hardened runtime, secure timestamp)"
(cd "$SRC" && RELEASE=1 SIGN_TIMESTAMP=1 SIGN_ID="$ID" scripts/make-app.sh 2>&1 | grep -v 'replacing existing signature')
mv "$SRC/build/$NAME.app" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
FW="$APP/Contents/Frameworks/Sparkle.framework"
SIGNED=("$FW/Versions/B/Autoupdate" "$FW/Versions/B/Updater.app" "$FW" "$APP/Contents/Helpers/sidebar-host" "$APP")
for c in $SIGNED; do
  info=$(codesign -dvv "$c" 2>&1)
  [[ $info == *$'\n'Timestamp=* ]] || die "no secure timestamp on $c"
  [[ $info == *"flags=0x10000(runtime)"* ]] || die "no hardened runtime on $c"
  [[ $info == *"TeamIdentifier=${${ID##*\(}%\)}"* ]] || die "not signed by our team: $c"
done
echo "hardened runtime + secure timestamp + our team: app and ${#SIGNED[@]} pieces"
ENT=$(codesign -d --entitlements - --xml "$APP" 2>/dev/null | plutil -convert json -o - - 2>/dev/null || echo '{}')
[[ $ENT == '{}' ]] || die "unexpected entitlements: $ENT"
echo "entitlements: $ENT"

notarize() {   # $1: a .zip or .dmg. Saves Apple's log (read it even on success).
  if (( DRY )); then echo "DRY RUN skip: xcrun notarytool submit ${1:t} --keychain-profile $PROFILE --wait"; return; fi
  local out id; out=$(xcrun notarytool submit "$1" --keychain-profile "$PROFILE" --wait 2>&1) || true
  echo "$out"
  id=$(sed -nE 's/^ *id: ([0-9a-f-]{36}).*/\1/p' <<<"$out" | head -n1)
  [[ -n "$id" ]] && xcrun notarytool log "$id" --keychain-profile "$PROFILE" "$OUT/notary-${1:t}.json" >/dev/null 2>&1 || true
  grep -q 'status: Accepted' <<<"$out" || die "notarization of ${1:t} not accepted; log: $OUT/notary-${1:t}.json"
}
staple() {
  if (( DRY )); then echo "DRY RUN skip: xcrun stapler staple ${1:t}"; return; fi
  xcrun stapler staple "$1" && xcrun stapler validate "$1"
}

step "notarize + staple the app"
ditto -c -k --keepParent "$APP" "$OUT/$FILE-notarize.zip"
notarize "$OUT/$FILE-notarize.zip"; staple "$APP"; rm -f "$OUT/$FILE-notarize.zip"

step "DMG"
VENV=build/dmgbuild-venv   # dmgbuild (MIT) writes the Finder layout without driving Finder; pinned, outside the snapshot
[[ -x $VENV/bin/dmgbuild ]] || { python3 -m venv $VENV && $VENV/bin/pip install -q --disable-pip-version-check 'dmgbuild==2.0.0'; }
BG=$OUT/dmg; mkdir -p "$BG"
# background.svg is drawn at 2x (1320 × 800 px, 660 × 400 pt window); the 1x copy is scaled down from it.
sips -s format png release/dmg/background.svg --out "$BG/bg@2x.png" >/dev/null
sips -z 400 660 "$BG/bg@2x.png" --out "$BG/bg.png" >/dev/null
tiffutil -cathidpicheck "$BG/bg.png" "$BG/bg@2x.png" -out "$BG/background.tiff" >/dev/null 2>&1
$VENV/bin/dmgbuild -s release/dmg/settings.py -D app="$APP" -D background="$BG/background.tiff" "$NAME" "$DMG" >/dev/null
codesign --force --timestamp --sign "$ID" "$DMG"
notarize "$DMG"; staple "$DMG"

step "Gatekeeper"
if (( DRY )); then
  spctl -a -vv -t exec "$APP" 2>&1 | sed 's/^/  /' || true
  echo "  (expected in a dry run: 'Unnotarized Developer ID'. A real run must say 'Notarized Developer ID'.)"
else
  spctl -a -vv -t exec "$APP" 2>&1 | tee "$OUT/spctl.txt" | grep >/dev/null 'Notarized Developer ID' || die "spctl: app not accepted as Notarized Developer ID"
  spctl -a -vv -t open --context context:primary-signature "$DMG" 2>&1 | tee -a "$OUT/spctl.txt" | grep >/dev/null accepted || die "spctl: DMG rejected"
  sed 's/^/  /' "$OUT/spctl.txt"
fi

step "SHA-256"
(cd "$OUT" && shasum -a 256 "${DMG:t}" | tee "${DMG:t}.sha256")
echo "size: $(du -h "$DMG" | cut -f1)"

step "Sparkle appcast (EdDSA-signed with the key in the login Keychain)"
SPARKLE=$SRC/.build/artifacts/sparkle/Sparkle/bin
mkdir -p "$OUT/updates"; cp "$DMG" "$OUT/updates/"
# Keep earlier releases' entries: put the live appcast.xml in build/release/updates/ first (APPCAST=path).
[[ -n "${APPCAST:-}" ]] && cp "$APPCAST" "$OUT/updates/appcast.xml"
"$SPARKLE/generate_appcast" --account sidekick-sidebar --download-url-prefix "$PREFIX" --maximum-deltas 0 \
  --link https://sidekick.howappsrun.com "$OUT/updates"
grep -q 'sparkle:edSignature=' "$OUT/updates/appcast.xml" || die "appcast entry is not signed"
cp "$OUT/updates/appcast.xml" "$OUT/appcast.xml"
echo "appcast: $OUT/appcast.xml (DMG served from $PREFIX${DMG:t})"

step "done"
(( DRY )) && echo "DRY RUN finished: signed + timestamped, NOT notarized. Re-run without --dry-run to notarize." \
          || echo "Release ready: upload the DMG to $PREFIX, then appcast.xml next to the feed URL in Info.plist."
echo "$DMG"
