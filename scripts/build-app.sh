#!/bin/sh
# Builds TuneMender.app from the SwiftPM package. Needs: brew install taglib cmake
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
binary="$app/Contents/MacOS/TuneMender"
# Only the helper links the visual engines. Include them in development builds too.
arch=$(lipo -archs "$binary")
visual=$(ARCH="$arch" ./scripts/build-visual-engines.sh)
mkdir -p "$app/Contents/Helpers" "$app/Contents/Frameworks" "$app/Contents/Resources/MilkDrop"
cp "$visual/Helpers/TuneMenderVisual" "$app/Contents/Helpers/"
for dylib in libprojectM-4.4.dylib libgoom.dylib libavs.dylib; do
    cp "$visual/Frameworks/$dylib" "$app/Contents/Frameworks/"
done
cp -R "$visual/Resources/AVS" "$visual/Resources/licenses" "$app/Contents/Resources/"
cp Visualizations/MilkDrop/*.milk "$app/Contents/Resources/MilkDrop/"
cp LICENSE "$app/Contents/Resources/licenses/TuneMender-LICENSE.txt"
cp NOTICE "$app/Contents/Resources/licenses/TuneMender-NOTICE.txt"
# The scenes supplied, the skins supplied as files, and the guides to writing each.
mkdir -p "$app/Contents/Resources/Visualizations" "$app/Contents/Resources/Skins" "$app/Contents/Resources/docs"
cp Visualizations/*.tmviz "$app/Contents/Resources/Visualizations/"
cp Skins/*.tmskin "$app/Contents/Resources/Skins/"
if [ -f scripts/guide.py ]; then python3 scripts/guide.py "$app/Contents/Resources/docs"; fi
# The guide of the booth, read inside the app.
cp docs/mixing.md docs/mixing.fr.md "$app/Contents/Resources/docs/"
# The interface in every language of scripts/l10n.
python3 -B scripts/l10n/build.py "$app/Contents/Resources"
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
# Use the same titles as the localised menus, and the same audio types as Open With.
python3 -B - "$app/Contents/Info.plist" <<'PYTHON'
import plistlib, sys
sys.path.insert(0, "scripts/l10n")
import keys

path = sys.argv[1]
with open(path, "rb") as source:
    info = plistlib.load(source)
types = info["CFBundleDocumentTypes"]
types.append(dict(CFBundleTypeName=keys.FOLDER, CFBundleTypeRole="Viewer",
                  LSHandlerRank="Alternate", LSItemContentTypes=["public.folder"]))
music = [uti for kind in types for uti in kind.get("LSItemContentTypes", [])]
info["NSServices"] = [dict(NSMessage=message, NSMenuItem={"default": title}, NSSendFileTypes=music,
                           NSRequiredContext={}, NSPortName=info["CFBundleName"])
                      for message, title in keys.SERVICES.items()]
info["UTExportedTypeDeclarations"] = []
for ext, (suffix, name, parent) in keys.DOCUMENTS.items():
    uti = info["CFBundleIdentifier"] + "." + suffix
    info["UTExportedTypeDeclarations"].append(dict(
        UTTypeIdentifier=uti, UTTypeDescription=name, UTTypeConformsTo=[parent],
        UTTypeTagSpecification={"public.filename-extension": [ext]}))
    types.append(dict(CFBundleTypeName=name, CFBundleTypeRole="Viewer",
                      LSHandlerRank="Owner", LSItemContentTypes=[uti]))
with open(path, "wb") as target:
    plistlib.dump(info, target, sort_keys=False)
PYTHON
if [ "${STANDALONE:-}" = 1 ]; then
    # TagLib: the binary is linked against Homebrew's copy, which targets the macOS it was built
    # on; the application carries in its place the project's build of the same version for macOS
    # 14 (scripts/build-taglib.sh), checked to give every symbol the binary uses.
    library=$(otool -L "$binary" | awk '/libtag\./ { print $1; exit }')
    [ -n "$library" ] || { echo "TagLib not found in the binary's libraries" >&2; exit 1; }
    taglib=$(./scripts/build-taglib.sh)
    linked=$(otool -L "$binary" | awk '/libtag\./ { print $NF; exit }' | tr -d ')')
    built=$(otool -L "$taglib" | awk 'NR == 2 { print $NF }' | tr -d ')')
    [ "$linked" = "$built" ] || {
        echo "The binary uses TagLib $linked, scripts/build-taglib.sh builds $built: give it that version" >&2; exit 1; }
    needed=$(mktemp); offered=$(mktemp)
    nm -u "$binary" | grep TagLib | sort -u > "$needed"
    nm -gU "$taglib" | awk '{ print $NF }' | sort -u > "$offered"
    absent=$(comm -23 "$needed" "$offered")
    rm -f "$needed" "$offered"
    [ -z "$absent" ] || { echo "Missing from the TagLib built by the project:" >&2; echo "$absent" >&2; exit 1; }
    mkdir -p "$app/Contents/Frameworks"
    name=$(basename "$library")
    cp "$taglib" "$app/Contents/Frameworks/$name"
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
    cp "$(dirname "$taglib")"/licenses/* "$app/Contents/Resources/licenses/"
    {
        cat <<'TEXT'
TuneMender reads Classic skins with code of its own. The rectangles of the pictures of a skin,
the places of the controls in its windows and the table of its letters come from the webamp
project (https://github.com/captbaritone/webamp, revision 435cc18a0774369168027c556e0e6c79523e318b).
No skin, picture or other asset of webamp or of any player is included.

TEXT
        cat third-party/webamp-LICENSE.txt
    } > "$app/Contents/Resources/licenses/webamp.txt"
    # Every binary inside opens on the oldest macOS the application declares.
    for file in "$binary" "$app/Contents/Frameworks/$name" "$app/Contents/Helpers/ffmpeg"; do
        minos=$(otool -l "$file" | awk '/LC_BUILD_VERSION/ { found = 1 } found && $1 == "minos" { print $2; exit }')
        [ "$minos" = 14.0 ] || { echo "$file needs macOS ${minos:-?}, the application declares 14.0" >&2; exit 1; }
    done
    ./scripts/check-ffmpeg.sh "$app" >&2
fi
codesign --force --sign - "$app"
./scripts/check-visual-engines.sh "$app"
echo "$app"
