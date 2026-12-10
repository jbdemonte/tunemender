#!/bin/sh
# Builds the ffmpeg shipped inside TuneMender: one static executable that reads the audio
# formats the application handles, writes MP3, and decodes for the player, as it plays, the
# formats macOS does not read (Ogg, Opus, WMA, Monkey's Audio, WavPack, Musepack, DSD…).
# LGPL: no --enable-gpl, no --enable-nonfree. Result in vendor/ffmpeg/ (not versioned),
# rebuilt only when a version or an option below changes.
#   FORCE=1   builds again even when vendor/ffmpeg/ is up to date
set -eu
cd "$(dirname "$0")/.."
root=$(pwd)

ffmpeg_version=9.1
ffmpeg_url=https://ffmpeg.org/releases/ffmpeg-$ffmpeg_version.tar.xz
ffmpeg_sha256=1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433
lame_version=4.0
lame_url=https://downloads.sourceforge.net/project/lame/lame/$lame_version/lame-$lame_version.tar.gz
lame_sha256=3df5124d5ad3a98312ffd7ba6a9b36230e4f8a3e66d3ce0f425e336c32d216eb
target=14.0

# Relative paths to LAME below: the configure line is kept in the binary, and must not
# carry the folders of whoever built it.
# What the application needs: its formats in, MP3 out; and, for the player, the formats macOS
# does not read in, raw samples out on a pipe.
options="--disable-everything --disable-autodetect --disable-doc --disable-debug
--disable-network --disable-ffplay --disable-ffprobe --disable-avdevice --disable-swscale
--disable-shared --enable-static --enable-libmp3lame
--enable-protocol=file,pipe
--enable-demuxer=mp3,flac,mov,ogg,asf,ape,wv,tta,tak,mpc,mpc8,matroska,ac3,eac3,dts,dtshd,dsf,iff,au,amr,shorten,wav,aiff,caf
--enable-decoder=mp3,mp3float,flac,aac,alac,vorbis,opus,mp1,mp1float,mp2,mp2float,wmav1,wmav2,wmapro,wmalossless,wmavoice,ape,wavpack,tta,tak,mpc7,mpc8,ac3,eac3,dca,dsd_lsbf,dsd_msbf,dsd_lsbf_planar,dsd_msbf_planar,amrnb,amrwb,shorten,speex,pcm_s16le,pcm_s24le,pcm_s32le,pcm_f32le,pcm_s16be,pcm_s24be,pcm_s32be,pcm_u8,pcm_s8,pcm_mulaw,pcm_alaw
--enable-parser=mpegaudio,flac,aac,vorbis,opus,ac3,dca,tak
--enable-encoder=libmp3lame,pcm_s16le,pcm_f32le
--enable-muxer=mp3,wav,pcm_f32le
--enable-filter=aresample,aformat,anull"
options=$(echo $options)
lame="--extra-cflags=-I../prefix/include --extra-ldflags=-L../prefix/lib"

out=$root/vendor/ffmpeg
stamp="ffmpeg $ffmpeg_version $ffmpeg_sha256
lame $lame_version $lame_sha256
macOS $target $(uname -m)
$options $lame"
if [ "${FORCE:-}" != 1 ] && [ -x "$out/ffmpeg" ] && [ "$(cat "$out/stamp" 2>/dev/null)" = "$stamp" ]; then
    echo "$out/ffmpeg"
    exit 0
fi

work=$root/.build/ffmpeg-work
rm -rf "$work"
mkdir -p "$work"
trap 'rm -rf "$work"' EXIT

fetch() { # url sha256 file
    curl -fsSL -o "$3" "$1"
    got=$(shasum -a 256 "$3" | cut -d' ' -f1)
    [ "$got" = "$2" ] || { echo "Wrong checksum for $1: $got" >&2; exit 1; }
}
jobs=$(sysctl -n hw.ncpu)
export MACOSX_DEPLOYMENT_TARGET=$target

echo "LAME ${lame_version}…" >&2
fetch "$lame_url" "$lame_sha256" "$work/lame.tar.gz"
tar -xzf "$work/lame.tar.gz" -C "$work"
(cd "$work/lame-$lame_version" &&
    ./configure --prefix="$work/prefix" --disable-shared --enable-static --disable-frontend --disable-decoder > "$work/lame.log" 2>&1 &&
    make -j"$jobs" install >> "$work/lame.log" 2>&1) || { tail -30 "$work/lame.log" >&2; exit 1; }

echo "FFmpeg ${ffmpeg_version}…" >&2
fetch "$ffmpeg_url" "$ffmpeg_sha256" "$work/ffmpeg.tar.xz"
tar -xJf "$work/ffmpeg.tar.xz" -C "$work"
(cd "$work/ffmpeg-$ffmpeg_version" &&
    ./configure $options $lame > "$work/ffmpeg.log" 2>&1 &&
    make -j"$jobs" ffmpeg >> "$work/ffmpeg.log" 2>&1) || { tail -30 "$work/ffmpeg.log" >&2; exit 1; }

rm -rf "$out"
mkdir -p "$out/licenses"
cp "$work/ffmpeg-$ffmpeg_version/ffmpeg" "$out/ffmpeg"
strip -x "$out/ffmpeg"
cp "$work/ffmpeg-$ffmpeg_version/COPYING.LGPLv2.1" "$out/licenses/LGPL-2.1.txt"
cp "$work/lame-$lame_version/COPYING" "$out/licenses/LAME-COPYING.txt"
cat > "$out/licenses/FFmpeg-and-LAME.txt" <<TEXT
TuneMender converts audio with FFmpeg, a separate program shipped beside it
(Contents/Helpers/ffmpeg), which encodes MP3 with LAME.

FFmpeg $ffmpeg_version — https://ffmpeg.org — GNU Lesser General Public License, version 2.1 or later
  Source: $ffmpeg_url
  SHA-256: $ffmpeg_sha256
LAME $lame_version — https://lame.sourceforge.io — GNU Library General Public License (see LAME-COPYING.txt)
  Source: $lame_url
  SHA-256: $lame_sha256

Both are built unmodified, for macOS $target and later ($(uname -m)), by scripts/build-ffmpeg.sh
of TuneMender. FFmpeg is configured with:

  ./configure $options $lame

To use another ffmpeg, give its path in Settings → General: it replaces this one.
TEXT
printf '%s\n' "$stamp" > "$out/stamp"
echo "$out/ffmpeg"
