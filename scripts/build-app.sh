#!/bin/sh
# Builds TuneMender.app from the SwiftPM package. Needs: brew install taglib
#   OUT=<folder>      where the application goes (default: build)
#   VERSION=<x.y>     marketing version (default: 0.1)
#   BUILD=<n>         build number (default: 1)
#   CONFIG=debug      a debug build, which keeps the screen-capture switches (default: release)
#   STANDALONE=1      embeds TagLib, so that the application runs on a Mac without Homebrew
set -eu
cd "$(dirname "$0")/.."
out=${OUT:-build}
version=${VERSION:-0.1}
number=${BUILD:-1}
config=${CONFIG:-release}
swift build -c "$config" --product TuneMenderApp
app=$out/TuneMender.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp assets/AppIcon.icns assets/icon-512.png "$app/Contents/Resources/"
cp ".build/$config/TuneMenderApp" "$app/Contents/MacOS/TuneMender"
# The interface in every language of scripts/l10n.
python3 scripts/l10n/build.py "$app/Contents/Resources"
cat > "$app/Contents/Info.plist" <<PLIST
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
    <key>CFBundleShortVersionString</key><string>$version</string>
    <key>CFBundleVersion</key><string>$number</string>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
    <key>NSHumanReadableCopyright</key><string>© 2026 Jean-Baptiste DEMONTE. PolyForm Noncommercial License 1.0.0.</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSRemovableVolumesUsageDescription</key><string>TuneMender reads and fixes the music on your removable drives.</string>
</dict>
</plist>
PLIST
if [ "${STANDALONE:-}" = 1 ]; then
    # TagLib comes from Homebrew: copy it inside and point the binary at the copy.
    binary="$app/Contents/MacOS/TuneMender"
    library=$(otool -L "$binary" | awk '/libtag\./ { print $1; exit }')
    [ -n "$library" ] || { echo "TagLib not found in the binary's libraries" >&2; exit 1; }
    mkdir -p "$app/Contents/Frameworks"
    name=$(basename "$library")
    cp -L "$library" "$app/Contents/Frameworks/$name"
    chmod u+w "$app/Contents/Frameworks/$name"
    install_name_tool -id "@rpath/$name" "$app/Contents/Frameworks/$name"
    install_name_tool -change "$library" "@executable_path/../Frameworks/$name" "$binary"
    left=$(otool -L "$binary" "$app/Contents/Frameworks/$name" | grep -E "/opt/homebrew|/usr/local" || true)
    [ -z "$left" ] || { echo "Still tied to Homebrew:" >&2; echo "$left" >&2; exit 1; }
    codesign --force --sign - "$app/Contents/Frameworks/$name"
fi
codesign --force --sign - "$app"
echo "$app"
