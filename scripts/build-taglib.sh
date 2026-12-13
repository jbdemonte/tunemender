#!/bin/sh
# Builds the TagLib shipped inside TuneMender, for macOS 14 and later: Homebrew's copy, which the
# application is linked against while it is developed, targets the macOS of the Mac it was built
# on, and would keep the application from opening on an older one. Same version, same options and
# same exported symbols as Homebrew's (build-app.sh checks it), so it replaces that copy as it is.
# Result in vendor/taglib/ (not versioned), rebuilt only when a version or an option below changes.
#   FORCE=1          builds again even when vendor/taglib/ is up to date
#   SOURCES=<folder> only downloads the source archive there, checked, and stops
set -eu
cd "$(dirname "$0")/.."
root=$(pwd)

taglib_version=2.3.2
taglib_url=https://taglib.org/releases/taglib-$taglib_version.tar.gz
taglib_sha256=3ca2d8afaa7f1cf7f6ed10e511ebc368bfacd6dcaa3dbfa690b89e502e8963dc
target=14.0
options="-DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=ON -DCMAKE_OSX_DEPLOYMENT_TARGET=$target
-DBUILD_TESTING=OFF -DBUILD_EXAMPLES=OFF -DBUILD_BINDINGS=OFF -DWITH_ZLIB=ON"
options=$(echo $options)

fetch() { # url sha256 file
    curl -fsSL -o "$3" "$1"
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
# The utfcpp headers it needs come inside its archive (3rdparty/utfcpp).
(cmake -S "$work/taglib-$taglib_version" -B "$work/build" $options -DCMAKE_INSTALL_PREFIX="$work/prefix" \
    > "$work/taglib.log" 2>&1 &&
    cmake --build "$work/build" -j "$(sysctl -n hw.ncpu)" --target install >> "$work/taglib.log" 2>&1) ||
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
TuneMender, with CMake and:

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
