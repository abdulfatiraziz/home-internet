#!/bin/zsh
# Builds "Home Internet.app" (menu bar app) and routerctl, then installs the app to ~/Applications.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
BIN=$(swift build -c release --show-bin-path)

APP="build/Home Internet.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/HomeInternet" "$APP/Contents/MacOS/HomeInternet"
cp "$BIN/routerctl" build/routerctl

# App icon, drawn by the app itself (Logo.swift)
rm -rf build/AppIcon.iconset
"$BIN/HomeInternet" --make-iconset build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Home Internet</string>
  <key>CFBundleDisplayName</key><string>Home Internet</string>
  <key>CFBundleIdentifier</key><string>io.github.abdulfatiraziz.homeinternet</string>
  <key>CFBundleExecutable</key><string>HomeInternet</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSLocalNetworkUsageDescription</key><string>Home Internet reads your home router to show speed and which devices use the internet.</string>
</dict>
</plist>
PLIST

# Ad-hoc signature with a stable "designated requirement" (the bundle id), so the Keychain
# keeps trusting the app after a rebuild instead of asking for your login password again.
ID=io.github.abdulfatiraziz.homeinternet
codesign --force -s - -r="designated => identifier \"$ID\"" "$APP"
mkdir -p ~/Applications
rm -rf ~/Applications/"Home Internet.app"
cp -R "$APP" ~/Applications/
echo "Installed: ~/Applications/Home Internet.app"
