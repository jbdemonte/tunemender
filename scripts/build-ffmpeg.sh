#!/bin/sh
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Jean-Baptiste DEMONTE. Unlike the rest of TuneMender, this script is under the
# MIT License, so that it can go with the sources it builds: its text is third-party/
# build-scripts-LICENSE.txt in TuneMender's repository, LICENSE.txt beside it in the sources archive.
#
# Builds the ffmpeg shipped inside TuneMender: one static executable that reads the audio
# formats the application handles, writes MP3, and decodes for the player, as it plays, the
# formats macOS does not read (Ogg, Opus, WMA, Monkey's Audio, WavPack, Musepack, DSD…).
# LGPL: no --enable-gpl, no --enable-nonfree. Result in vendor/ffmpeg/ (not versioned),
# rebuilt only when a version or an option below changes.
#   FORCE=1          builds again even when vendor/ffmpeg/ is up to date
#   SOURCES=<folder> only downloads the four source archives there, checked, and stops
#   ARCHIVES=<folder> takes the four source archives from that folder, as SOURCES= leaves them,
#                    instead of downloading them: nothing then goes to the network
set -eu
if [ -n "${ARCHIVES:-}" ]; then ARCHIVES=$(cd "$ARCHIVES" && pwd); fi
cd "$(dirname "$0")/.."
root=$(pwd)

ffmpeg_version=9.1
ffmpeg_url=https://ffmpeg.org/releases/ffmpeg-$ffmpeg_version.tar.xz
ffmpeg_sha256=1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433
lame_version=4.0
lame_url=https://downloads.sourceforge.net/project/lame/lame/$lame_version/lame-$lame_version.tar.gz
lame_sha256=3df5124d5ad3a98312ffd7ba6a9b36230e4f8a3e66d3ce0f425e336c32d216eb
gme_version=0.6.6
gme_url=https://github.com/libgme/game-music-emu/releases/download/$gme_version/libgme-$gme_version-src.tar.gz
gme_sha256=e24407e28b0f9cff49fe725c9b5f71c0d6afd85176e907a3413188dc8dc142b7
mpt_version=0.8.10
mpt_dir=libopenmpt-$mpt_version+release.autotools
mpt_url=https://lib.openmpt.org/files/libopenmpt/src/$mpt_dir.tar.gz
mpt_sha256=976d259288c40cd285771f77d09eff3d02514511d5677ecfcfb53be5013317e2
target=14.0

# Relative paths to LAME below: the configure line is kept in the binary, and must not
# carry the folders of whoever built it.
# What the application needs: its formats in, MP3 out; and, for the player, the formats macOS
# does not read in, raw samples out on a pipe.
options="--disable-everything --disable-autodetect --disable-doc --disable-debug
--disable-network --disable-ffplay --disable-ffprobe --disable-avdevice --enable-swscale
--disable-shared --enable-static --enable-libmp3lame --enable-libgme --enable-libopenmpt
--enable-protocol=file,pipe
--enable-demuxer=mp3,flac,mov,ogg,asf,ape,wv,tta,tak,mpc,mpc8,matroska,ac3,eac3,dts,dtshd,dsf,iff,au,amr,shorten,wav,aiff,caf,libgme,libopenmpt,avi
--enable-decoder=mp3,mp3float,flac,aac,alac,vorbis,opus,mp1,mp1float,mp2,mp2float,wmav1,wmav2,wmapro,wmalossless,wmavoice,ape,wavpack,tta,tak,mpc7,mpc8,ac3,eac3,dca,dsd_lsbf,dsd_msbf,dsd_lsbf_planar,dsd_msbf_planar,amrnb,amrwb,shorten,speex,pcm_s16le,pcm_s24le,pcm_s32le,pcm_f32le,pcm_s16be,pcm_s24be,pcm_s32be,pcm_u8,pcm_s8,pcm_mulaw,pcm_alaw
--enable-decoder=h264,hevc,av1,mpeg4,mpeg2video,mpeg1video,msmpeg4v2,msmpeg4v3,wmv1,wmv2,wmv3,vc1,vp8,vp9,mjpeg,movtext,webvtt,srt,subrip,ass,ssa,text
--enable-parser=mpegaudio,flac,aac,vorbis,opus,ac3,dca,tak,h264,hevc,av1,mpeg4video,mpegvideo,vc1,vp8,vp9
--enable-encoder=libmp3lame,pcm_s16le,pcm_f32le,ppm,srt,subrip
--enable-muxer=mp3,wav,pcm_f32le,image2pipe,srt
--enable-filter=aresample,aformat,anull,afade,apad,format,fps,scale,setsar,transpose,hflip,vflip,rotate"
options=$(echo $options)
link="--extra-cflags=-I../prefix/include --extra-ldflags=-L../prefix/lib --extra-libs=-lc++"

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
    fetch "$ffmpeg_url" "$ffmpeg_sha256" "$SOURCES/ffmpeg-$ffmpeg_version.tar.xz"
    fetch "$lame_url" "$lame_sha256" "$SOURCES/lame-$lame_version.tar.gz"
    fetch "$gme_url" "$gme_sha256" "$SOURCES/libgme-$gme_version-src.tar.gz"
    fetch "$mpt_url" "$mpt_sha256" "$SOURCES/$mpt_dir.tar.gz"
    exit 0
fi

out=$root/vendor/ffmpeg
stamp="ffmpeg $ffmpeg_version $ffmpeg_sha256
lame $lame_version $lame_sha256
libgme $gme_version $gme_sha256
libopenmpt $mpt_version $mpt_sha256
macOS $target $(uname -m)
recipe $(shasum -a 256 scripts/build-ffmpeg.sh | cut -d' ' -f1)
$options $link"
if [ "${FORCE:-}" != 1 ] && [ -x "$out/ffmpeg" ] && [ "$(cat "$out/stamp" 2>/dev/null)" = "$stamp" ]; then
    echo "$out/ffmpeg"
    exit 0
fi

mkdir -p "$root/.build"
work=$(mktemp -d "$root/.build/ffmpeg-work.XXXXXX")
trap 'rm -rf "$work"' EXIT

jobs=$(sysctl -n hw.ncpu)
export MACOSX_DEPLOYMENT_TARGET=$target

echo "LAME ${lame_version}…" >&2
fetch "$lame_url" "$lame_sha256" "$work/lame.tar.gz"
tar -xzf "$work/lame.tar.gz" -C "$work"
(cd "$work/lame-$lame_version" &&
    ./configure --prefix="$work/prefix" --disable-shared --enable-static --disable-frontend --disable-decoder > "$work/lame.log" 2>&1 &&
    make -j"$jobs" install >> "$work/lame.log" 2>&1) || { tail -30 "$work/lame.log" >&2; exit 1; }

echo "Game Music Emu ${gme_version}…" >&2
fetch "$gme_url" "$gme_sha256" "$work/gme.tar.gz"
tar -xzf "$work/gme.tar.gz" -C "$work"
(cmake -S "$work/libgme-$gme_version" -B "$work/gme-build" -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="$work/prefix" -DBUILD_SHARED_LIBS=OFF -DGME_BUILD_SHARED=OFF \
    -DGME_BUILD_STATIC=ON -DGME_ZLIB=OFF -DGME_BUILD_TESTING=OFF -DGME_BUILD_EXAMPLES=OFF \
    -DGME_YM2612_EMU=Nuked > "$work/gme.log" 2>&1 &&
    cmake --build "$work/gme-build" -j "$jobs" --target install >> "$work/gme.log" 2>&1) || { tail -30 "$work/gme.log" >&2; exit 1; }

echo "libopenmpt ${mpt_version}…" >&2
fetch "$mpt_url" "$mpt_sha256" "$work/openmpt.tar.gz"
tar -xzf "$work/openmpt.tar.gz" -C "$work"
export PKG_CONFIG_LIBDIR="$work/prefix/lib/pkgconfig"
unset PKG_CONFIG_PATH
(cd "$work/$mpt_dir" &&
    ./configure --prefix="$work/prefix" --disable-shared --enable-static --without-mpg123 \
        --without-ogg --without-vorbis --without-vorbisfile --without-portaudio --without-portaudiocpp \
        --without-sndfile --without-flac --disable-openmpt123 --disable-examples --disable-tests \
        --without-zlib --without-pulseaudio --without-sdl2 > "$work/openmpt.log" 2>&1 &&
    make -j"$jobs" install >> "$work/openmpt.log" 2>&1) || { tail -30 "$work/openmpt.log" >&2; exit 1; }

echo "FFmpeg ${ffmpeg_version}…" >&2
fetch "$ffmpeg_url" "$ffmpeg_sha256" "$work/ffmpeg.tar.xz"
tar -xJf "$work/ffmpeg.tar.xz" -C "$work"
(cd "$work/ffmpeg-$ffmpeg_version" &&
    ./configure $options $link > "$work/ffmpeg.log" 2>&1 &&
    make -j"$jobs" ffmpeg >> "$work/ffmpeg.log" 2>&1) || { tail -30 "$work/ffmpeg.log" >&2; exit 1; }

outside=$(otool -L "$work/ffmpeg-$ffmpeg_version/ffmpeg" | tail -n +2 | grep -v -E '^[[:space:]]*(/usr/lib/|/System/)' || true)
[ -z "$outside" ] || { echo "Unexpected library: $outside" >&2; exit 1; }
package="$work/package"
mkdir -p "$package/licenses"
cp "$work/ffmpeg-$ffmpeg_version/ffmpeg" "$package/ffmpeg"
strip -x "$package/ffmpeg"
cp "$work/ffmpeg-$ffmpeg_version/COPYING.LGPLv2.1" "$package/licenses/LGPL-2.1.txt"
cp "$work/lame-$lame_version/COPYING" "$package/licenses/LAME-COPYING.txt"
cp "$work/libgme-$gme_version/license.txt" "$package/licenses/GME-LICENSE.txt"
cp "$work/libgme-$gme_version/gme/ext/LICENSE" "$package/licenses/GME-EMU2413-LICENSE.txt"
cp "$work/$mpt_dir/LICENSE" "$package/licenses/OpenMPT-LICENSE.txt"
cp "$work/$mpt_dir/src/mpt/LICENSE.BSL-1.0.txt" "$package/licenses/OpenMPT-BSL-1.0.txt"
cat > "$package/licenses/FFmpeg-and-LAME.txt" <<TEXT
TuneMender decodes local media and converts audio with FFmpeg, a separate program shipped beside it
(Contents/Helpers/ffmpeg), which encodes MP3 with LAME.

FFmpeg $ffmpeg_version — https://ffmpeg.org — GNU Lesser General Public License, version 2.1 or later
  Source: $ffmpeg_url
  SHA-256: $ffmpeg_sha256
LAME $lame_version — https://lame.sourceforge.io — GNU Library General Public License (see LAME-COPYING.txt)
  Source: $lame_url
  SHA-256: $lame_sha256

Game Music Emu $gme_version — LGPL 2.1 or later (see GME-LICENSE.txt)
  Source: $gme_url
  SHA-256: $gme_sha256
libopenmpt $mpt_version — BSD 3-Clause (see OpenMPT-LICENSE.txt and OpenMPT-BSL-1.0.txt)
  Source: $mpt_url
  SHA-256: $mpt_sha256

All are built unmodified, for macOS $target and later ($(uname -m)), by scripts/build-ffmpeg.sh
of TuneMender. FFmpeg is configured with:

  ./configure $options $link

To use another ffmpeg, give its path in Settings → General: it replaces this one.
TEXT
printf '%s\n' "$stamp" > "$package/stamp"
mkdir -p "$(dirname "$out")"
if [ -d "$out" ]; then mv "$out" "$work/previous"; fi
if ! mv "$package" "$out"; then
    if [ -d "$work/previous" ]; then mv "$work/previous" "$out"; fi
    exit 1
fi
echo "$out/ffmpeg"
