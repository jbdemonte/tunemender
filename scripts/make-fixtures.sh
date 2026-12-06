#!/bin/sh
# Regenerates the one-second silent test files. Needs ffmpeg and python3.
set -eu
cd "$(dirname "$0")/../Tests/TuneMenderCoreTests/Fixtures"
tags='-metadata title=Titre -metadata artist=Artiste -metadata album=Album -metadata album_artist=Groupe -metadata track=3 -metadata date=2020'
gen() { rate=$1; shift; ffmpeg -nostdin -v error -y -f lavfi -i "anullsrc=r=$rate:cl=stereo" -t 1 $tags "$@"; }
gen 44100 -c:a libmp3lame -b:a 32k -id3v2_version 3 v23.mp3
gen 44100 -c:a libmp3lame -b:a 32k -id3v2_version 4 v24.mp3
# An old rip: its tags are in an ID3v1 block only.
gen 44100 -c:a libmp3lame -b:a 32k -id3v2_version 0 v1.mp3
python3 - <<'PY'
field = lambda text, size: text.encode("latin-1").ljust(size, b"\x00")
block = b"TAG" + field("Titre", 30) + field("Artiste", 30) + field("Album", 30) + b"2020" + field("", 28) + b"\x00\x03" + b"\xff"
assert len(block) == 128
open("v1.mp3", "ab").write(block)
PY
gen 44100 -c:a flac cd.flac
gen 192000 -c:a flac -sample_fmt s32 -bits_per_raw_sample 24 hires.flac
gen 44100 -c:a aac -b:a 32k aac.m4a
gen 44100 -c:a vorbis -strict -2 -b:a 32k vorbis.ogg
gen 48000 -c:a libopus -b:a 16k voice.opus
# FLAC stream preceded by an ID3v2.3 tag holding one TIT2 frame.
python3 - <<'PY'
frame = b"TIT2" + (7).to_bytes(4, "big") + b"\x00\x00" + b"\x00Prefix"
size = len(frame)
syncsafe = bytes([(size >> 21) & 0x7F, (size >> 14) & 0x7F, (size >> 7) & 0x7F, size & 0x7F])
open("id3prefix.flac", "wb").write(b"ID3\x03\x00\x00" + syncsafe + frame + open("cd.flac", "rb").read())
PY
ls -l
