#!/bin/bash
set -euo pipefail
# Generate original fixtures via a full development ffmpeg, then exercise the
# restricted helper and TuneMender's decoders. No generated media is retained.
cd "$(dirname "$0")/.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
printf '1\n00:00:00,250 --> 00:00:01,750\nBlue & gold\n\n2\n00:00:02,000 --> 00:00:03,000\nStill here\n' > "$out/side.srt"
make_clip() {
    local file="$out/$1" rate="$2" video="$3" audio="$4"
    shift 4
    ffmpeg -y -hide_banner -loglevel error -f lavfi -i "testsrc2=size=352x192:rate=$rate:duration=4" \
        -f lavfi -i 'sine=frequency=440:duration=4' -f lavfi -i 'sine=frequency=880:duration=4' \
        -i "$out/side.srt" -map 0:v:0 -map 1:a -map 2:a -map 1:a \
        -metadata:s:a:0 language=eng -metadata:s:a:1 language=eng -metadata:s:a:1 title=Commentary \
        -c:v "$video" -c:a "$audio" "$@" "$file"
}
make_clip test.mp4 24000/1001 libx264 aac -map 3:s -c:s mov_text
make_clip test.mkv 30 libx264 aac -map 3:s -c:s srt
make_clip test.avi 25 mpeg4 libmp3lame
make_clip test.webm 30000/1001 libvpx-vp9 libopus -map 3:s -c:s webvtt
make_clip test.wmv 24 wmv2 wmav2
ffmpeg -y -hide_banner -loglevel error -display_rotation 90 -i "$out/test.mp4" -map 0:v -c copy "$out/portrait.mp4"
ffmpeg -y -hide_banner -loglevel error -i "$out/test.webm" -map 0:a:0 -c copy "$out/music.webm"

ffmpeg -y -hide_banner -loglevel error -f lavfi -i "color=black:size=64x36:rate=30000/1001:duration=1802" \
    -f lavfi -i "anullsrc=r=48000:cl=stereo:d=1802" -vf "drawbox=x=0:y=0:w=64:h=36:color=white:t=fill:enable='gte(t,1800)'" \
    -c:v libx264 -preset ultrafast -c:a aac "$out/drift.mkv"
TUNEMENDER_MEDIA_FIXTURES="$out" swift test --filter MediaTests

[[ "${TUNEMENDER_MEDIA_GUI:-0}" == 1 ]] || exit 0
bin=$(swift build --show-bin-path)
app="$out/MediaCheck.app/Contents"
mkdir -p "$app/MacOS" "$out/home/Library" "$out/appdata"
cp -c "$bin/TuneMenderApp" "$app/MacOS/MediaCheck"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>MediaCheck</string>
  <key>CFBundleIdentifier</key><string>local.tunemender.media-check</string>
  <key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
HOME="$out/home" CFFIXED_USER_HOME="$out/home" TUNEMENDER_DATA="$out/appdata" \
TUNEMENDER_DO="vis.media:$out" TUNEMENDER_SNAP="$out/timeout.png" TUNEMENDER_SNAP_AFTER=35 \
"$app/MacOS/MediaCheck" -launchWindow main -ffmpegPath "$PWD/vendor/ffmpeg/ffmpeg" -musicServersEnabled NO
test ! -f "$out/timeout.png"
