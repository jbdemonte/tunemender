#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Jean-Baptiste DEMONTE. See third-party/build-scripts-LICENSE.txt.
# Usage: third-party-sources.sh <out.zip>. Publish beside the application.
set -eu
cd "$(dirname "$0")/.."
out=$1
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
dir="$stage/TuneMender-third-party-sources"
mkdir -p "$dir/sources" "$dir/scripts/visual-engines" "$dir/third-party/visual-engines"
for component in ffmpeg taglib visual-engines; do
    SOURCES="$dir/sources" "./scripts/build-$component.sh"
    cp "scripts/build-$component.sh" "$dir/scripts/"
done
if [ "${UPDATE_MODE:-off}" != off ]; then
    SOURCES="$dir/sources" ./scripts/prepare-sparkle.sh
    cp scripts/prepare-sparkle.sh scripts/sign-app.sh "$dir/scripts/"
fi
cp scripts/check-visual-engines.sh scripts/test-visual-engines.py scripts/third-party-sources.sh "$dir/scripts/"
cp scripts/visual-engines/*.c scripts/visual-engines/*.h scripts/visual-engines/Info.plist \
    scripts/visual-engines/*.patch scripts/visual-engines/sources.py scripts/visual-engines/macamp.sha256 \
    "$dir/scripts/visual-engines/"
cp third-party/build-scripts-LICENSE.txt "$dir/scripts/LICENSE.txt"
cp third-party/build-scripts-LICENSE.txt third-party/webamp-LICENSE.txt "$dir/third-party/"
cp third-party/visual-engines/*.txt "$dir/third-party/visual-engines/"
{
    cat <<'TEXT'
The source of the free software inside TuneMender
================================================

Build offline
-------------

Extract the entire archive and open a terminal in this directory. Use a Mac
with Xcode command line tools, Python 3, CMake 3.21 or later and pkg-config.
No checkout or network connection is needed. Each command verifies its inputs.

  ARCHIVES=sources ./scripts/build-ffmpeg.sh
  ARCHIVES=sources ./scripts/build-taglib.sh
  ARCHIVES=sources ./scripts/build-visual-engines.sh
  ./scripts/check-visual-engines.sh

The results are in vendor/ffmpeg, vendor/taglib and vendor/visual-engines.
Use FORCE=1 alongside ARCHIVES=sources to rebuild a cached dependency.
To change a library, keep the verified inputs intact and edit the patches or
build scripts. Rebuild the helper and all three libraries together for the
TMV2 protocol. Keep both projectM.patch and textures.patch to retain offscreen
rendering, playback time and in-memory pack textures. The MIT terms for
TuneMenderVisual and the build machinery are
in scripts/LICENSE.txt.

What is included
----------------

* FFmpeg, LGPL 2.1 or later, with LAME (LGPL), Game Music Emu (LGPL 2.1 or
  later) and libopenmpt (BSD 3-Clause) built in.
* TagLib, LGPL 2.1 or Mozilla Public License 1.1.
* The TuneMenderVisual helper, projectM 4.1.8 (LGPL 2.1 or later), GOOM
  1.99.4 (LGPL 2.1), AVS 2.81d and the 35 classic presets (BSD 3-Clause).
  See third-party/visual-engines/Visual-engines.txt for the credits and changes.

Updater-enabled builds also include Sparkle 2.11.0 sources. The signed
binary distribution is pinned in scripts/prepare-sparkle.sh. The app
includes its full licence in Contents/Resources/licenses/Sparkle.txt.

The tarballs are pristine upstream archives. sources/macamp holds the original
MacAmp licence and exactly the required vendor and preset files from revision
76a54046e90d14cee8db4651c9ac1cfa42317928. scripts/visual-engines/macamp.sha256
lists every file in that subset. Its full original download was
https://codeload.github.com/alexrel/macamp/tar.gz/76a54046e90d14cee8db4651c9ac1cfa42317928
SHA-256 e62dbad4a1e2b38001af2fef01cb22c1b27521d3a68cdae5cc91ff76fb464de2.

TuneMender builds FFmpeg and TagLib from the archives as supplied. The GOOM
and AVS trees already contain MacAmp's changes. TuneMender applies the dated
AVS and projectM patches in scripts/visual-engines/ during the build. The
licences in the inputs and third-party/ are also collected by the build scripts
in vendor/ and shipped in TuneMender.app/Contents/Resources/licenses.
The Nullsoft notice in md_fft.txt covers both projectM's MilkdropFFT and
AVS's md_fft. NS-EEL v2 in WDL-EEL2 credits Cockos Incorporated (2004–2013)
and Nullsoft, Inc. (1999–2003).

The optional integration test runs against a complete application in an
accelerated OpenGL session, using the MilkDrop presets supplied with the app.

  python3 -B scripts/test-visual-engines.py /path/to/TuneMender.app

Replace components and sign a local copy
----------------------------------------

Quit TuneMender. Work on a copy of the app for the same architecture. Replace
one or more components with compatible builds that keep their install names.
These commands replace all components in a local copy named TuneMender.app.

  app=TuneMender.app
  cp vendor/ffmpeg/ffmpeg "$app/Contents/Helpers/"
  cp vendor/taglib/libtag.2.dylib "$app/Contents/Frameworks/"
  cp vendor/visual-engines/Helpers/TuneMenderVisual "$app/Contents/Helpers/"
  cp vendor/visual-engines/Frameworks/*.dylib "$app/Contents/Frameworks/"
  install_name_tool -id @rpath/libtag.2.dylib "$app/Contents/Frameworks/libtag.2.dylib"
  for file in "$app"/Contents/Frameworks/*.dylib "$app"/Contents/Helpers/*; do
      codesign --force --sign - "$file" || exit 1
  done
  codesign --force --sign - "$app"
  codesign --verify --deep --strict "$app"

Tarballs and SHA-256
--------------------
TEXT
    (cd "$dir/sources" && shasum -a 256 *.tar.*)
} > "$dir/README.txt"
ditto -c -k --norsrc --noextattr --noqtn --keepParent "$dir" "$stage/sources.zip"
mv -f "$stage/sources.zip" "$out"
echo "$out"
