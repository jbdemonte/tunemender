#!/bin/sh
# Checks the ffmpeg shipped in an application: check-ffmpeg.sh <TuneMender.app>
# Fails unless it is there, signed, free of outside libraries and of GPL options, converts
# one file of each format the application handles, and comes with its licenses.
set -eu
cd "$(dirname "$0")/.."
app=$1
ffmpeg=$app/Contents/Helpers/ffmpeg
fail() { echo "❌ ffmpeg: $1" >&2; exit 1; }
[ -x "$ffmpeg" ] || fail "missing from $app"
codesign --verify "$ffmpeg" 2>/dev/null || fail "not signed"
outside=$(otool -L "$ffmpeg" | tail -n +2 | grep -v -E '^[[:space:]]*(/usr/lib/|/System/)' || true)
[ -z "$outside" ] || fail "tied to libraries outside macOS: $outside"
banner=$("$ffmpeg" -hide_banner -version)
case $banner in *enable-gpl*|*enable-nonfree*|*enable-version3*) fail "built with GPL, version 3 or non-free options" ;; esac
case $banner in */Users/*|*/home/*) fail "its configuration names a personal folder" ;; esac
demuxers=$("$ffmpeg" -hide_banner -demuxers)
for demuxer in libgme libopenmpt; do
    echo "$demuxers" | awk -v name="$demuxer" '$2 == name { found=1 } END { exit !found }' || fail "missing $demuxer"
done
for name in GME-LICENSE.txt GME-EMU2413-LICENSE.txt OpenMPT-LICENSE.txt OpenMPT-BSL-1.0.txt LGPL-2.1.txt LAME-COPYING.txt FFmpeg-and-LAME.txt; do
    [ -s "$app/Contents/Resources/licenses/$name" ] || fail "license file $name missing"
done
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
seconds() { afinfo "$1" | awk '/estimated duration/ { print $3 }'; }
for sample in cd.flac hires.flac aac.m4a alac.m4a vorbis.ogg voice.opus v23.mp3; do
    source=Tests/TuneMenderCoreTests/Fixtures/$sample
    # The arguments of Converter.convertToMP3.
    "$ffmpeg" -nostdin -v error -y -i "$source" -vn -map_metadata 0 -map_metadata 0:s:a:0 \
        -c:a libmp3lame -q:a 2 -id3v2_version 3 "$work/$sample.mp3" || fail "cannot convert $sample"
    wanted=$(seconds "$source" 2>/dev/null || true)
    got=$(seconds "$work/$sample.mp3")
    [ -n "$got" ] || fail "$sample: the MP3 is not readable"
    if [ -n "$wanted" ]; then
        awk -v a="$wanted" -v b="$got" 'BEGIN { d = a - b; if (d < 0) d = -d; exit !(d <= 0.5) }' || fail "$sample: $wanted s became $got s"
    else
        awk -v b="$got" 'BEGIN { exit !(b > 0.5) }' || fail "$sample: the MP3 is empty"
    fi
done
echo "ffmpeg: all good ($(echo "$banner" | head -1 | cut -d' ' -f1-3), $(($(stat -f %z "$ffmpeg") / 1024)) KB)"
