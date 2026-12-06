#!/bin/sh
# Builds build/TuneMender.app from the SwiftPM package. Needs: brew install taglib
set -eu
cd "$(dirname "$0")/.."
swift build -c release --product TuneMenderApp
app=build/TuneMender.app
# The application under its former name is no longer built.
rm -rf "$app" build/FormerApp.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp assets/AppIcon.icns assets/icon-512.png "$app/Contents/Resources/"
cp .build/release/TuneMenderApp "$app/Contents/MacOS/TuneMender"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>TuneMender</string>
    <key>CFBundleDisplayName</key><string>TuneMender</string>
    <key>CFBundleIdentifier</key><string>io.github.jbdemonte.tunemender</string>
    <key>CFBundleExecutable</key><string>TuneMender</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleDevelopmentRegion</key><string>fr</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSRemovableVolumesUsageDescription</key><string>TuneMender lit et corrige la musique de votre carte SD.</string>
</dict>
</plist>
PLIST
codesign --force --sign - "$app"
echo "$app"
