#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Jean-Baptiste DEMONTE. See third-party/build-scripts-LICENSE.txt.
# Build the isolated helper, replaceable libraries and associated resources.
# SOURCES=dir exports verified sources only. ARCHIVES=dir never downloads anything.
# FORCE=1 rebuilds the libraries. ARCH defaults to this Mac's architecture.
set -euo pipefail
if [ -n "${ARCHIVES:-}" ]; then ARCHIVES=$(cd "$ARCHIVES" && pwd); fi
cd "$(dirname "$0")/.."
root=$PWD
recipe=scripts/visual-engines
if [ -n "${SOURCES:-}" ]; then
    exec python3 -B "$recipe/sources.py" "$SOURCES"
fi
arch=${ARCH:-$(uname -m)}
case "$arch" in
    arm64) simd=(-I../compat/arm64) ;;
    x86_64) simd=(-mssse3) ;;
    *) echo "Unsupported visual architecture: $arch" >&2; exit 1 ;;
esac
export MACOSX_DEPLOYMENT_TARGET=14.0
target=(-arch "$arch" -mmacosx-version-min="$MACOSX_DEPLOYMENT_TARGET")
out=$root/vendor/visual-engines
mkdir -p "$root/vendor"
work=$(mktemp -d "$root/vendor/visual-work.XXXXXX")
trap 'rm -rf "$work"' EXIT
package=$work/package
libs=$package/Frameworks
licenses=$package/Resources/licenses
stamp="$(echo "macOS $MACOSX_DEPLOYMENT_TARGET $arch"
    shasum -a 256 scripts/build-visual-engines.sh "$recipe"/{sources.py,macamp.sha256,avs.patch,projectM.patch,textures.patch} \
        third-party/build-scripts-LICENSE.txt third-party/visual-engines/*.txt)"

build_projectm() {
    echo 'projectM 4.1.8…' >&2
    tar -xzf "$work/libprojectM-4.1.8.tar.gz" -C "$work"
    local src=$work/libprojectM-4.1.8
    patch -s -f -F0 -p1 -d "$src/src/libprojectM" < "$recipe/projectM.patch"
    patch -s -f -F0 -p1 -d "$src/src/libprojectM" < "$recipe/textures.patch"
    cmake -S "$src" -B "$work/cmake" -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$work/install" -DCMAKE_OSX_ARCHITECTURES="$arch" \
        -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET" \
        -DENABLE_SYSTEM_PROJECTM_EVAL=OFF -DENABLE_SYSTEM_GLM=OFF -DBUILD_SHARED_LIBS=ON \
        -DENABLE_PLAYLIST=OFF -DBUILD_TESTING=OFF -DENABLE_SDL_UI=OFF \
        -DCMAKE_DISABLE_FIND_PACKAGE_Git=ON -DCMAKE_DISABLE_FIND_PACKAGE_BISON=ON \
        -DCMAKE_DISABLE_FIND_PACKAGE_FLEX=ON '-DCMAKE_IGNORE_PREFIX_PATH=/opt/homebrew;/usr/local' \
        > "$work/projectM.log" 2>&1 || { tail -40 "$work/projectM.log" >&2; exit 1; }
    if grep -E '^[A-Za-z0-9_]+_(INCLUDE_DIR|LIBRARY)[A-Za-z0-9_]*:[A-Z]+=.*(/opt/homebrew|/usr/local)' \
        "$work/cmake/CMakeCache.txt" >&2; then
        echo 'projectM found dependencies outside macOS' >&2; exit 1
    fi
    cmake --build "$work/cmake" --target install -j "$jobs" >> "$work/projectM.log" 2>&1 ||
        { tail -40 "$work/projectM.log" >&2; exit 1; }
    cp -L "$work/install/lib/libprojectM-4.4.dylib" "$libs/"
    cp -R "$work/install/include/projectM-4" "$package/include/"
    cp "$src/LICENSE.txt" "$licenses/projectM-LGPL-2.1.txt"
    cp "$src/COPYING" "$licenses/projectM-COPYING.txt"
    cp "$src/vendor/hlslparser/LICENSE" "$licenses/HLSL-parser.txt"
    cp "$src/vendor/projectm-eval/LICENSE.md" "$licenses/projectm-eval.txt"
}

build_goom() (
    echo 'GOOM 1.99.4…' >&2
    cd "$work/macamp/MacAmp/Vendor/GOOM"
    clang -std=gnu11 -O2 -fwrapv -fvisibility=hidden "${target[@]}" \
        -Wno-pointer-sign -Wno-absolute-value -Wno-deprecated-non-prototype -Wno-comment \
        -dynamiclib -install_name @rpath/libgoom.dylib -current_version 1.99.4 \
        MacAmpGoom.c core/{filters,gfontlib,goom_core,graphic,ifs,ifs_display,lines,readme,surf3d,surface,tentacle3d}.c \
        -o "$libs/libgoom.dylib"
    cp MacAmpGoom.h "$package/include/"
    cp GOOM-LICENSE.txt "$licenses/"
)

build_avs() (
    echo 'AVS 2.81d…' >&2
    cd "$work/macamp/MacAmp/Vendor/AVS/avs"
    patch -s -f -F0 -p1 < "$root/$recipe/avs.patch"
    # The portable EEL2 interpreter needs neither a JIT nor executable memory.
    flags=("${target[@]}" "${simd[@]}" -O2 -fvisibility=hidden -w -DNO_MMX -DNO_FFMPEG
           -D_USE_MATH_DEFINES -DWFMO -DEEL_TARGET_PORTABLE -DSIMD_MODE_X86_SSE)
    mkdir obj
    printf '%s\n' vis_avs/*.cpp uuid.cpp 3rdparty/{md_fft,pevents}.cpp | grep -v '^vis_avs/e_svp.cpp$' |
        xargs -P "$jobs" -I{} /bin/bash -c 'clang++ -std=c++14 "$@" -c "$0" -o "obj/${0##*/}.o"' '{}' "${flags[@]}"
    printf '%s\n' platform.c platform_macos.c 3rdparty/WDL-EEL2/eel2/nseel-*.c |
        xargs -P "$jobs" -I{} /bin/bash -c 'clang -std=gnu11 "$@" -c "$0" -o "obj/${0##*/}.o"' '{}' "${flags[@]}"
    clang++ "${target[@]}" -dynamiclib -install_name @rpath/libavs.dylib -current_version 2.82 \
        -Wl,-dead_strip obj/*.o -o "$libs/libavs.dylib"
    strip -x "$libs/libavs.dylib"
    cp vis_avs/avs.h "$package/include/"
    cp ../AVS-LICENSE.txt ../compat/arm64/SSE2NEON-LICENSE.txt "$licenses/"
    cp 3rdparty/WDL-EEL2/LICENSE.txt "$licenses/WDL-EEL2.txt"
    cp 3rdparty/LICENSE.{json,pevents,stb_image}.txt "$licenses/"
    sed -n '1,/^\*\//p' 3rdparty/md_fft.cpp > "$licenses/md_fft.txt"
)

# Explicit offline inputs are always checked, including when a build is cached.
if [ -n "${ARCHIVES:-}" ]; then python3 -B "$recipe/sources.py" "$work"; fi
if [ "${FORCE:-}" != 1 ] && [ "$(cat "$out/stamp" 2>/dev/null)" = "$stamp" ]; then
    (cd "$out" && shasum -a 256 -c checksums >/dev/null)
    package=$out
    libs=$package/Frameworks
else
    jobs=$(sysctl -n hw.ncpu 2>/dev/null || echo 4)
    if [ -z "${ARCHIVES:-}" ]; then python3 -B "$recipe/sources.py" "$work"; fi
    mkdir -p "$libs" "$licenses" "$package/include" "$package/Helpers"
    build_projectm
    build_goom
    build_avs
    cp -R "$work/macamp/MacAmp/Resources/AVS" "$package/Resources/"
    cp "$work/macamp/LICENSE" "$licenses/MacAmp-MIT.txt"
    cp third-party/build-scripts-LICENSE.txt "$licenses/TuneMenderVisual-MIT.txt"
    cp third-party/visual-engines/*.txt "$licenses/"
    for dylib in "$libs"/*.dylib; do codesign --force --sign - "$dylib" >&2; done
    printf '%s\n' "$stamp" > "$package/stamp"
    (cd "$package" && find Frameworks Resources include -type f -print0 | xargs -0 shasum -a 256 > checksums)
fi

# Always relink the small helper so editing it doesn't require rebuilding C++.
helper=$work/TuneMenderVisual
clang -std=gnu11 -O2 -Wno-deprecated-declarations "${target[@]}" -I"$package/include" "$recipe"/*.c \
    "$libs"/{libgoom,libavs,libprojectM-4.4}.dylib -framework Accelerate -framework OpenGL \
    -Wl,-rpath,@executable_path/../Frameworks -Wl,-sectcreate,__TEXT,__info_plist,"$recipe/Info.plist" -o "$helper"
codesign --force --sign - "$helper" >&2
mv -f "$helper" "$package/Helpers/"
if [ "$package" != "$out" ]; then
    if [ -d "$out" ]; then mv "$out" "$work/previous"; fi
    if ! mv "$package" "$out"; then
        if [ -d "$work/previous" ]; then mv "$work/previous" "$out"; fi
        exit 1
    fi
fi
echo "$out"
