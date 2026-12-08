#!/bin/zsh
# Builds the app and wraps it as a real macOS app bundle.
#   scripts/make-app.sh             development build: ~/Applications/Sidebar Dev.app (debug, ad-hoc signed, never updates)
#   RELEASE=1 scripts/make-app.sh   release build: build/Sidekick Sidebar.app (universal, Resources/Info.plist,
#                                   Developer ID + hardened runtime). SIGN_TIMESTAMP=1 adds Apple's secure timestamp
#                                   (scripts/release.sh does); SIGN_ID picks the identity (default: first Developer ID).
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}

if [[ "${RELEASE:-0}" == 1 ]]; then
  swift build -c release --arch arm64 --arch x86_64
  BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
  APP="$PWD/build/Sidekick Sidebar.app"; EXE=SidekickSidebar
else
  swift build -c debug
  BIN="$(swift build -c debug --show-bin-path)"
  APP="$HOME/Applications/Sidebar Dev.app"; EXE=Sidebar
fi
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Frameworks" "$APP/Contents/Resources"
cp "$BIN/SidekickSidebar" "$APP/Contents/MacOS/$EXE"
cp "$BIN/sidebar-host" "$APP/Contents/Helpers/sidebar-host"
ditto "$BIN/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
# Sparkle's XPC services are only for sandboxed apps; this app isn't sandboxed.
rm -rf "$APP/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices" "$APP/Contents/Frameworks/Sparkle.framework/XPCServices"
cp Resources/AppIcon.icns "$APP/Contents/Resources/" # light icon; sources in Resources/icon/

if [[ "${RELEASE:-0}" == 1 ]]; then
  cp Resources/Info.plist "$APP/Contents/Info.plist"
  ID="${SIGN_ID:-$(security find-identity -v -p codesigning | sed -nE 's/.*"(Developer ID Application: [^"]+)".*/\1/p' | head -n1)}"
  [[ -n "$ID" ]] || { echo "no Developer ID Application certificate in the Keychain"; exit 1; }
  TS=--timestamp=none; [[ "${SIGN_TIMESTAMP:-0}" == 1 ]] && TS=--timestamp
  sign() { codesign --force --options runtime $TS --sign "$ID" "$@"; }
  # Inside out: Sparkle's helpers, the framework, our Chrome helper, then the app with its entitlements.
  FW="$APP/Contents/Frameworks/Sparkle.framework"
  sign "$FW/Versions/B/Autoupdate"; sign "$FW/Versions/B/Updater.app"; sign "$FW"
  sign "$APP/Contents/Helpers/sidebar-host"
  sign --entitlements Resources/SidekickSidebar.entitlements "$APP"
  codesign --verify --deep --strict "$APP"
  echo "built + signed (${ID%%\(*}): $APP"
  exit 0
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>dev.sidebarapp.dev</string>
  <key>CFBundleName</key><string>Sidebar Dev</string>
  <key>CFBundleExecutable</key><string>Sidebar</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
# ad-hoc: local use only
codesign --force --sign - "$APP/Contents/Frameworks/Sparkle.framework" "$APP/Contents/Helpers/sidebar-host" "$APP" >/dev/null 2>&1
# The app registers its Chrome helper itself at launch (AppDelegate.registerChromeHelper).
echo "built: $APP"
