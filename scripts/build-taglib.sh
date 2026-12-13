#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Jean-Baptiste DEMONTE. Unlike the rest of TuneMender, this script is under the
# MIT License, so that it can go with the sources it builds: its text is third-party/
# build-scripts-LICENSE.txt in TuneMender's repository, LICENSE.txt beside it in the sources archive.
#
# Builds the TagLib shipped inside TuneMender, for macOS 14 and later: Homebrew's copy, which the
# application is linked against while it is developed, targets the macOS of the Mac it was built
# on, and would keep the application from opening on an older one. Same version, same options and
# same exported symbols as Homebrew's (build-app.sh checks it), so it replaces that copy as it is.
# Result in vendor/taglib/ (not versioned), rebuilt only when a version or an option below changes.
#   FORCE=1          builds again even when vendor/taglib/ is up to date
#   SOURCES=<folder> only downloads the source archive there, checked, and stops
#   ARCHIVES=<folder> takes the source archive from that folder, as SOURCES= leaves it, instead of
#                    downloading it: nothing then goes to the network
set -eu
if [ -n "${ARCHIVES:-}" ]; then ARCHIVES=$(cd "$ARCHIVES" && pwd); fi
cd "$(dirname "$0")/.."
root=$(pwd)

taglib_version=2.3.2
taglib_url=https://taglib.org/releases/taglib-$taglib_version.tar.gz
taglib_sha256=3ca2d8afaa7f1cf7f6ed10e511ebc368bfacd6dcaa3dbfa690b89e502e8963dc
target=14.0
# Nothing from Homebrew: CMake would take the utfcpp headers it installed before those of TagLib's
# own archive, and the source published beside a release would no longer be what was built.
options="-DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON -DCMAKE_OSX_DEPLOYMENT_TARGET=$target
-DBUILD_TESTING=OFF -DBUILD_EXAMPLES=OFF -DBUILD_BINDINGS=OFF -DWITH_ZLIB=ON
-DCMAKE_IGNORE_PREFIX_PATH=/opt/homebrew;/usr/local"
options=$(echo $options)

fetch() { # url sha256 file
    if [ -n "${ARCHIVES:-}" ]; then
        cp "$ARCHIVES/${1##*/}" "$3" || { echo "Missing in $ARCHIVES: ${1##*/}" >&2; exit 1; }
    else
        curl -fsSL -o "$3" "$1"
    fi
    got=$(shasum -a 256 "$3" | cut -d' ' -f1)
    [ "$got" = "$2" ] || { echo "Wrong checksum for $1: $got" >&2; exit 1; }
}

if [ -n "${SOURCES:-}" ]; then
    mkdir -p "$SOURCES"
    fetch "$taglib_url" "$taglib_sha256" "$SOURCES/taglib-$taglib_version.tar.gz"
    exit 0
fi

out=$root/vendor/taglib
stamp="taglib $taglib_version $taglib_sha256
macOS $target $(uname -m)
recipe $(shasum -a 256 scripts/build-taglib.sh | cut -d' ' -f1)
$options"
if [ "${FORCE:-}" != 1 ] && [ -f "$out/libtag.2.dylib" ] && [ "$(cat "$out/stamp" 2>/dev/null)" = "$stamp" ]; then
    echo "$out/libtag.2.dylib"
    exit 0
fi

mkdir -p "$root/.build"
work=$(mktemp -d "$root/.build/taglib-work.XXXXXX")
trap 'rm -rf "$work"' EXIT
export MACOSX_DEPLOYMENT_TARGET=$target

echo "TagLib ${taglib_version}…" >&2
fetch "$taglib_url" "$taglib_sha256" "$work/taglib.tar.gz"
tar -xzf "$work/taglib.tar.gz" -C "$work"
cmake -S "$work/taglib-$taglib_version" -B "$work/build" $options -DCMAKE_INSTALL_PREFIX="$work/prefix" \
    > "$work/taglib.log" 2>&1 || { tail -30 "$work/taglib.log" >&2; exit 1; }
# The utfcpp headers come from its archive (3rdparty/utfcpp), zlib from macOS, nothing from elsewhere.
grep -q -E "Using utfcpp from .*/taglib-$taglib_version/3rdparty/utfcpp\$" "$work/taglib.log" ||
    { echo "TagLib did not take the utfcpp of its archive:" >&2; grep utfcpp "$work/taglib.log" >&2; exit 1; }
if grep -E '^[A-Za-z0-9_]+_(INCLUDE_DIR|LIBRARY)[A-Za-z0-9_]*:[A-Z]+=.*(/opt/homebrew|/usr/local)' "$work/build/CMakeCache.txt" >&2; then
    echo "TagLib found the files above outside macOS" >&2; exit 1
fi
cmake --build "$work/build" -j "$(sysctl -n hw.ncpu)" --target install >> "$work/taglib.log" 2>&1 ||
    { tail -30 "$work/taglib.log" >&2; exit 1; }

library="$work/prefix/lib/libtag.2.dylib"
outside=$(otool -L "$library" | tail -n +3 | grep -v -E '^[[:space:]]*(/usr/lib/|/System/)' || true)
[ -z "$outside" ] || { echo "Unexpected library: $outside" >&2; exit 1; }
package="$work/package"
mkdir -p "$package/licenses"
cp -L "$library" "$package/libtag.2.dylib"
cp "$work/taglib-$taglib_version/COPYING.LGPL" "$package/licenses/TagLib-COPYING.LGPL.txt"
cp "$work/taglib-$taglib_version/COPYING.MPL" "$package/licenses/TagLib-COPYING.MPL.txt"
cat > "$package/licenses/TagLib.txt" <<TEXT
TuneMender reads and writes tags with TagLib (Contents/Frameworks/libtag.2.dylib), unmodified.

TagLib $taglib_version — https://taglib.org — GNU Lesser General Public License, version 2.1,
or Mozilla Public License, version 1.1 (see TagLib-COPYING.LGPL.txt and TagLib-COPYING.MPL.txt).
  Source: $taglib_url
  SHA-256: $taglib_sha256

Built unmodified, for macOS $target and later ($(uname -m)), by scripts/build-taglib.sh of
TuneMender, with the utfcpp headers of its own archive, the zlib of macOS, CMake and:

  $options

It is a separate library: replacing Contents/Frameworks/libtag.2.dylib with another build of
TagLib $taglib_version (and signing the application again) makes TuneMender use it.
TEXT
printf '%s\n' "$stamp" > "$package/stamp"
mkdir -p "$(dirname "$out")"
if [ -d "$out" ]; then mv "$out" "$work/previous"; fi
if ! mv "$package" "$out"; then
    if [ -d "$work/previous" ]; then mv "$work/previous" "$out"; fi
    exit 1
fi
echo "$out/libtag.2.dylib"
