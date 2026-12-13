#!/bin/sh
# Builds TuneMender.app from the SwiftPM package. Needs: brew install taglib
#   OUT=<folder>      where the application goes (default: build)
#   VERSION=<x.y>     marketing version (default: 0.1)
#   BUILD=<n>         build number (default: 1)
#   CONFIG=debug      a debug build, which keeps the screen-capture switches (default: release)
#   STANDALONE=1      embeds TagLib and ffmpeg (scripts/build-ffmpeg.sh), so that the application
#                     runs on a Mac where nothing else is installed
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
# The scenes supplied, the skins supplied as files, and the guides to writing each.
mkdir -p "$app/Contents/Resources/Visualizations" "$app/Contents/Resources/Skins" "$app/Contents/Resources/docs"
cp Visualizations/*.tmviz "$app/Contents/Resources/Visualizations/"
cp Skins/*.tmskin "$app/Contents/Resources/Skins/"
if [ -f scripts/guide.py ]; then python3 scripts/guide.py "$app/Contents/Resources/docs"; fi
# The guide of the booth, read inside the app.
cp docs/mixing.md docs/mixing.fr.md "$app/Contents/Resources/docs/"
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
    <key>NSMicrophoneUsageDescription</key><string>TuneMender mixes your voice with the music in the mixing booth, only while its microphone is turned on.</string>
    <key>NSRemovableVolumesUsageDescription</key><string>TuneMender reads and fixes the music on your removable drives.</string>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key><string>Audio</string>
            <key>CFBundleTypeRole</key><string>Viewer</string>
            <key>LSHandlerRank</key><string>Alternate</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>public.mp3</string>
                <string>com.apple.m4a-audio</string>
                <string>public.aac-audio</string>
                <string>org.xiph.flac</string>
                <string>com.microsoft.waveform-audio</string>
                <string>public.aiff-audio</string>
                <string>public.aifc-audio</string>
                <string>com.apple.coreaudio-format</string>
                <string>com.apple.protected-mpeg-4-audio-b</string>
                <string>com.apple.mpeg-4-ringtone</string>
            </array>
        </dict>
        <dict>
            <key>CFBundleTypeName</key><string>Playlist</string>
            <key>CFBundleTypeRole</key><string>Viewer</string>
            <key>LSHandlerRank</key><string>Alternate</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>public.m3u-playlist</string>
                <string>public.pls-playlist</string>
            </array>
        </dict>
        <dict>
            <key>CFBundleTypeName</key><string>Playlist</string>
            <key>CFBundleTypeRole</key><string>Viewer</string>
            <key>LSHandlerRank</key><string>Alternate</string>
            <key>CFBundleTypeExtensions</key>
            <array>
                <string>xspf</string>
                <string>wpl</string>
                <string>asx</string>
                <string>cue</string>
            </array>
        </dict>
        <dict>
            <key>CFBundleTypeName</key><string>Audio decoded by ffmpeg</string>
            <key>CFBundleTypeRole</key><string>Viewer</string>
            <key>LSHandlerRank</key><string>Alternate</string>
            <key>CFBundleTypeExtensions</key>
            <array>
                <string>ogg</string>
                <string>oga</string>
                <string>opus</string>
                <string>wma</string>
                <string>ape</string>
                <string>wv</string>
                <string>tta</string>
                <string>tak</string>
                <string>mpc</string>
                <string>mka</string>
                <string>webm</string>
                <string>ac3</string>
                <string>eac3</string>
                <string>dts</string>
                <string>dsf</string>
                <string>dff</string>
                <string>mp2</string>
                <string>mpa</string>
                <string>au</string>
                <string>snd</string>
                <string>amr</string>
                <string>spx</string>
                <string>shn</string>
                <string>gbs</string>
                <string>vgm</string>
                <string>nsf</string>
                <string>nsfe</string>
                <string>spc</string>
                <string>gym</string>
                <string>hes</string>
                <string>kss</string>
                <string>sap</string>
                <string>ay</string>
                <string>mod</string>
                <string>xm</string>
                <string>s3m</string>
                <string>stm</string>
                <string>it</string>
                <string>mptm</string>
                <string>med</string>
                <string>mtm</string>
                <string>669</string>
                <string>dbm</string>
                <string>ams</string>
                <string>far</string>
                <string>ult</string>
                <string>ptm</string>
                <string>okt</string>
                <string>amf</string>
                <string>dsm</string>
                <string>mdl</string>
                <string>mt2</string>
                <string>psm</string>
                <string>umx</string>
            </array>
        </dict>
        <dict>
            <key>CFBundleTypeName</key><string>Classic skin</string>
            <key>CFBundleTypeRole</key><string>Viewer</string>
            <key>LSHandlerRank</key><string>Alternate</string>
            <key>CFBundleTypeExtensions</key>
            <array>
                <string>wsz</string>
            </array>
        </dict>
    </array>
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
    # ffmpeg, built by the project for what the application converts; and every license.
    ffmpeg=$(./scripts/build-ffmpeg.sh)
    mkdir -p "$app/Contents/Helpers" "$app/Contents/Resources/licenses"
    cp "$ffmpeg" "$app/Contents/Helpers/ffmpeg"
    codesign --force --sign - "$app/Contents/Helpers/ffmpeg"
    cp "$(dirname "$ffmpeg")"/licenses/* "$app/Contents/Resources/licenses/"
    taglib=$(cd "$(dirname "$(readlink -f "$library")")/.." && pwd)
    cp "$taglib/COPYING.LGPL" "$app/Contents/Resources/licenses/TagLib-COPYING.LGPL.txt"
    cp "$taglib/COPYING.MPL" "$app/Contents/Resources/licenses/TagLib-COPYING.MPL.txt"
    cat > "$app/Contents/Resources/licenses/TagLib.txt" <<TEXT
TuneMender reads and writes tags with TagLib (Contents/Frameworks/$name), unmodified.

TagLib $(basename "$taglib") — https://taglib.org — GNU Lesser General Public License, version 2.1,
or Mozilla Public License, version 1.1 (see TagLib-COPYING.LGPL.txt and TagLib-COPYING.MPL.txt).
Source: https://github.com/taglib/taglib
TEXT
    # TuneMender's own licence and the notice its licence asks to go with every copy.
    cp LICENSE "$app/Contents/Resources/licenses/TuneMender-LICENSE.txt"
    cp NOTICE "$app/Contents/Resources/licenses/TuneMender-NOTICE.txt"
    cat > "$app/Contents/Resources/licenses/webamp.txt" <<'TEXT'
TuneMender reads Classic skins with code of its own. The rectangles of the pictures of a skin,
the places of the controls in its windows and the table of its letters come from the webamp
project (https://github.com/captbaritone/webamp, revision 435cc18a0774369168027c556e0e6c79523e318b).
No skin, picture or other asset of webamp or of any player is included.

The MIT License (MIT)

Copyright (c) [2015] [Jordan Eldredge]

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
TEXT
    ./scripts/check-ffmpeg.sh "$app" >&2
fi
codesign --force --sign - "$app"
echo "$app"
