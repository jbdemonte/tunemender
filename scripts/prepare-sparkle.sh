#!/bin/sh
# SPDX-License-Identifier: MIT
# Materialize the official distribution only for update-enabled builds.
# SPARKLE_ARCHIVES=/path disables networking and takes pre-fetched archives.
set -eu
cd "$(dirname "$0")/.."
version=2.11.0
root="$PWD/vendor/sparkle"
archives="$root/archives"
mkdir -p "$archives"

fetch() {
    file=$1 digest=$2 url=$3
    if [ -n "${SPARKLE_ARCHIVES:-}" ]; then
        path=$SPARKLE_ARCHIVES/$file
    else
        path=$archives/$file
        if [ ! -f "$path" ]; then
            tmp=$(mktemp "$archives/download.XXXXXXXX")
            trap 'rm -f "$tmp"' EXIT
            curl -fsSL --retry 2 --proto '=https' --proto-redir '=https' "$url" -o "$tmp"
            [ "$(shasum -a 256 "$tmp" | awk '{print $1}')" = "$digest" ] || exit 1
            mv "$tmp" "$path"
            trap - EXIT
        fi
    fi
    [ -s "$path" ] && [ "$(shasum -a 256 "$path" | awk '{print $1}')" = "$digest" ] || {
        echo "Missing or invalid Sparkle archive: $path" >&2
        exit 1
    }
}

if [ -n "${SOURCES:-}" ]; then
    fetch "Sparkle-$version.tar.gz" ff582ca10279673c4525a0da14ba6715f65743c7a1bfe8308c9a2a993ef0e688 \
        "https://codeload.github.com/sparkle-project/Sparkle/tar.gz/refs/tags/$version"
    cp "$path" "$SOURCES/"
    exit
fi
fetch "Sparkle-$version.tar.xz" 34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e \
    "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz"
stage=$(mktemp -d "$root/extract.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
tar -xJf "$path" -C "$stage" Sparkle.framework bin LICENSE
codesign --verify --deep --strict "$stage/Sparkle.framework"
for tool in sign_update generate_appcast generate_keys; do
    codesign --verify --strict "$stage/bin/$tool"
done
if [ -d "$root/$version" ]; then
    # Never invoke a modified signing tool from a previous build.
    python3 -B - "$stage" "$root/$version" <<'CHECK'
from hashlib import sha256
from pathlib import Path
import os, sys

def manifest(root):
    root = Path(root)
    return {str(p.relative_to(root)):
            ("link", os.readlink(p)) if p.is_symlink() else
            ("file", sha256(p.read_bytes()).digest()) if p.is_file() else ("directory",)
            for p in root.rglob("*")}
if manifest(sys.argv[1]) != manifest(sys.argv[2]):
    raise SystemExit("Modified Sparkle cache at " + sys.argv[2])
CHECK
else
    mv "$stage" "$root/$version"
fi
echo "$root/$version"
