#!/bin/sh
# Gathers, beside a release, the complete source of the free software TuneMender ships under the
# GNU LGPL: FFmpeg (with LAME and Game Music Emu inside, and libopenmpt) and TagLib. Their source
# archives exactly as published, checked against the SHA-256 of the build scripts, and the scripts
# that build them for the release. Usage: third-party-sources.sh <out.zip>
set -eu
cd "$(dirname "$0")/.."
out=$1
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
dir="$stage/TuneMender-third-party-sources"
mkdir -p "$dir/sources" "$dir/scripts"
SOURCES="$dir/sources" ./scripts/build-ffmpeg.sh
SOURCES="$dir/sources" ./scripts/build-taglib.sh
cp scripts/build-ffmpeg.sh scripts/build-taglib.sh "$dir/scripts/"
cp third-party/build-scripts-LICENSE.txt "$dir/scripts/LICENSE.txt"
{
    cat <<'TEXT'
The source of the free software inside TuneMender

TuneMender ships, beside its own code:
- FFmpeg, one static program (TuneMender.app/Contents/Helpers/ffmpeg), GNU LGPL 2.1 or later,
  with LAME (GNU LGPL), Game Music Emu (GNU LGPL 2.1 or later) and libopenmpt (BSD 3-Clause)
  built into it;
- TagLib, a library (TuneMender.app/Contents/Frameworks/libtag.2.dylib), GNU LGPL 2.1 or Mozilla
  Public License 1.1.

sources/ holds their source archives exactly as their projects publish them: TuneMender builds
them unmodified. scripts/ holds the two scripts that build them for TuneMender's release, with
every option used, under the MIT License (scripts/LICENSE.txt). From this folder, with Xcode's
command line tools, CMake and pkg-config, and without the network:

  ARCHIVES=sources ./scripts/build-ffmpeg.sh
  ARCHIVES=sources ./scripts/build-taglib.sh

check the archives against the SHA-256 below and write vendor/ffmpeg and vendor/taglib beside
scripts/. Without ARCHIVES=, they download the same archives from their projects. The licences
of the software itself are in TuneMender.app/Contents/Resources/licenses.

Replacing Contents/Helpers/ffmpeg or Contents/Frameworks/libtag.2.dylib with another build of the
same version, then signing the application again (codesign --force --deep --sign - TuneMender.app),
makes TuneMender use it.

Archives and their SHA-256:
TEXT
    (cd "$dir/sources" && shasum -a 256 *)
} > "$dir/README.txt"
rm -f "$out"
ditto -c -k --keepParent "$dir" "$out"
echo "$out"
