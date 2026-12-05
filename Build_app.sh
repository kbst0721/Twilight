#!/bin/bash
# Build_app.sh - builds Twilight.app from the Swift package.
#
#   ./Build_app.sh              build into ./dist/Twilight.app
#   ./Build_app.sh --install    also copy to /Applications
#   ./Build_app.sh --run        also launch it
#   ./Build_app.sh --debug      debug build
set -euo pipefail

APP_NAME="Twilight"
BUNDLE_ID="com.local.twilight"
VERSION="1.0.0"
BUILD_NUMBER="$(date +%y%m%d%H%M)"
MIN_MACOS="26.0"

CONFIG="release"; INSTALL=0; RUN=0
for arg in "$@"; do
  case "$arg" in
    --install) INSTALL=1 ;;
    --run)     RUN=1 ;;
    --debug)   CONFIG="debug" ;;
    -h|--help) sed -n '2,8p' "$0"; exit 0 ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done

cd "$(dirname "$0")"
ROOT="$(pwd)"
DIST="$ROOT/dist"
APP="$DIST/$APP_NAME.app"

say() { printf '\033[1m==> %s\033[0m\n' "$*"; }
die() { printf '\033[1;31merror: %s\033[0m\n' "$*" >&2; exit 1; }

[ "$(uname -s)" = "Darwin" ] || die "This script must be run on macOS."
command -v swift >/dev/null 2>&1 || die "swift not found. Install Xcode 26 or later, then run: xcode-select --install"

OS_MAJOR="$(sw_vers -productVersion | cut -d. -f1)"
[ "$OS_MAJOR" -ge 26 ] || die "macOS 26 or later is required (found $(sw_vers -productVersion))."

say "Building ($CONFIG)"
swift build -c "$CONFIG"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
BIN="$BIN_DIR/$APP_NAME"
[ -x "$BIN" ] || die "Built binary not found at $BIN"

say "Assembling $APP_NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$APP_NAME"

# App icon (best effort; the app still builds without it)
ICON_KEY=""
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
if [ -f "$ROOT/Tools/make_icon.swift" ] \
   && swift "$ROOT/Tools/make_icon.swift" "$TMP/icon_1024.png" >/dev/null 2>&1 \
   && [ -f "$TMP/icon_1024.png" ]; then
  SET="$TMP/AppIcon.iconset"
  mkdir -p "$SET"
  for s in 16 32 128 256 512; do
    sips -z $s $s             "$TMP/icon_1024.png" --out "$SET/icon_${s}x${s}.png"    >/dev/null
    sips -z $((s*2)) $((s*2)) "$TMP/icon_1024.png" --out "$SET/icon_${s}x${s}@2x.png" >/dev/null
  done
  if iconutil -c icns "$SET" -o "$APP/Contents/Resources/AppIcon.icns" 2>/dev/null; then
    ICON_KEY="<key>CFBundleIconFile</key><string>AppIcon</string>"
  fi
fi
[ -n "$ICON_KEY" ] || echo "  (app icon skipped)"

# Land polygons (Natural Earth, public domain). Fetched once at build time if missing;
# the app itself never downloads map data.
LAND="$ROOT/Resources/ne_50m_land.geojson"
if [ ! -f "$LAND" ] && [ -x "$ROOT/Tools/fetch_land.sh" ]; then
  say "Fetching land data"
  "$ROOT/Tools/fetch_land.sh" || echo "  (download failed)"
fi
if [ -f "$LAND" ]; then
  cp "$LAND" "$APP/Contents/Resources/ne_50m_land.geojson"
else
  echo "  (land data missing: the app falls back to the coarse built-in map)"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleExecutable</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>ja</string></array>
  <key>LSMinimumSystemVersion</key><string>$MIN_MACOS</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSSupportsAutomaticGraphicsSwitching</key><true/>
  <key>NSAppTransportSecurity</key>
  <dict>
    <key>NSExceptionDomains</key>
    <dict>
      <key>ip-api.com</key>
      <dict>
        <key>NSExceptionAllowsInsecureHTTPLoads</key><true/>
        <key>NSIncludesSubdomains</key><true/>
      </dict>
    </dict>
  </dict>
  $ICON_KEY
</dict>
</plist>
PLIST

printf 'APPL????' > "$APP/Contents/PkgInfo"

say "Signing (ad-hoc)"
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || echo "  (codesign skipped)"
xattr -cr "$APP" 2>/dev/null || true

say "Built: $APP"

if [ "$INSTALL" -eq 1 ]; then
  say "Installing to /Applications"
  rm -rf "/Applications/$APP_NAME.app"
  cp -R "$APP" "/Applications/$APP_NAME.app"
  APP="/Applications/$APP_NAME.app"
fi

if [ "$RUN" -eq 1 ]; then
  say "Launching"
  open "$APP"
fi

echo
echo "Done. Twilight asks for Touch ID only when you choose \"Show All Connections\"."