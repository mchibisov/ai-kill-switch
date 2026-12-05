#!/bin/zsh
# Build AI Kill Switch (menu bar app) into /Applications/AI Kill Switch.app and restart it.
#   app/build.sh            build, install, restart
#   app/build.sh --no-run   build into build/ only
#   app/build.sh --release  build zips, checksums and the signed latest.json for a GitHub release into build/dist
set -euo pipefail
case "${1:-}" in
  ""|--no-run|--release) ;;
  *) echo "Usage: app/build.sh [--no-run|--release]" >&2; exit 1 ;;
esac
ROOT="${0:A:h:h}"
VERSION=$(tr -d '[:space:]' < "$ROOT/VERSION")
BUILD=$(date -u +%y%m%d%H%M)
TARGET="arm64-apple-macos14.0"
OUT="$ROOT/build/AI Kill Switch.app"

rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources" "$OUT/Contents/Library/LaunchDaemons"
cp "$ROOT/app/local.ai-kill-switch.guard.plist" "$OUT/Contents/Library/LaunchDaemons/"

# Menu bar app
# Update manifest public key (private key: ~/.config/ai-kill-switch/update-private.key, never in the repo).
GEN="$ROOT/build/gen"; mkdir -p "$GEN"
printf 'let UPDATE_PUBLIC_KEY = "%s"\n' "$(tr -d '[:space:]' < "$ROOT/app/UpdateKey.txt")" > "$GEN/UpdateKey.swift"
swiftc -O -warnings-as-errors -module-cache-path "$ROOT/build/swift-cache" -swift-version 5 -target "$TARGET" -o "$OUT/Contents/MacOS/AIKillSwitch" \
  "$ROOT"/app/*.swift "$GEN/UpdateKey.swift"

cp "$ROOT/app/assets/AppIcon.icns" "$OUT/Contents/Resources/AppIcon.icns"
cp "$ROOT"/docs/MANUAL.md "$OUT/Contents/Resources/"
# Scripts and kill switch sources travel inside the bundle: the app needs no checkout.
mkdir -p "$OUT/Contents/Resources/bin" "$OUT/Contents/Resources/killswitch"
cp "$ROOT"/bin/{check-ai,ai-off,vpn-audit,orca-sleep-all} "$OUT/Contents/Resources/bin/"
cp "$ROOT"/killswitch/{ks,ks.pf,local.ks.guard.plist} "$OUT/Contents/Resources/killswitch/"

cat > "$OUT/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.ai-kill-switch</string>
  <key>CFBundleName</key><string>AI Kill Switch</string>
  <key>CFBundleDisplayName</key><string>AI Kill Switch</string>
  <key>CFBundleExecutable</key><string>AIKillSwitch</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST

# Ad-hoc signature.
codesign --force -s - "$OUT"
codesign --verify --deep --strict "$OUT"
echo "built $OUT ($VERSION, build $BUILD)"

[[ "${1:-}" == "--no-run" ]] && exit 0
if [[ "${1:-}" == "--release" ]]; then
  # GitHub Release assets: a versioned zip (named in the signed manifest and the Homebrew cask),
  # the same zip under a fixed name for install.sh, checksums, and latest.json for the in-app updater.
  python3 -m unittest discover -s "$ROOT/tests" >/dev/null 2>&1 || { echo "tests failed"; exit 1; }
  D="$ROOT/build/dist"; rm -rf "$D"; mkdir -p "$D"
  (cd "$ROOT/build" && ditto -c -k --sequesterRsrc --keepParent "AI Kill Switch.app" "$D/AIKillSwitch-$VERSION.zip")
  cp "$D/AIKillSwitch-$VERSION.zip" "$D/AIKillSwitch.zip"
  (cd "$D" && shasum -a 256 "AIKillSwitch-$VERSION.zip" > "AIKillSwitch-$VERSION.zip.sha256" && shasum -a 256 AIKillSwitch.zip > AIKillSwitch.zip.sha256)
  node "$ROOT/scripts/sign-update.js" "${UPDATE_KEY:-$HOME/.config/ai-kill-switch/update-private.key}" "$D/AIKillSwitch-$VERSION.zip" \
    "$VERSION" "$BUILD" "14.0" "https://github.com/mchibisov/ai-kill-switch/releases/download/v$VERSION/AIKillSwitch-$VERSION.zip" \
    "$ROOT/scripts/release-notes.json" "$D/latest.json" >/dev/null
  cp "$ROOT/install.sh" "$D/install.sh"
  ls -1 "$D"
  exit 0
fi
exec /bin/bash "$ROOT/install.sh" --local-app "$OUT"
