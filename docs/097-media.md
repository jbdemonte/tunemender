# Local MIDI and video

Open files with TuneMender from Finder, use the Play or Add service, or include their paths in a playlist. A queue can mix songs, movies and MIDI files. Movies stay out of automatic music scans, music favorites and history, the booth and drive transfers. Use a bookmark to keep a movie for later. A WebM containing only audio still behaves like a song.

## MIDI

The player accepts standard format 0 and 1 MIDI sequences in .mid, .midi and .kar files and the SMF payload of RIFF .rmi files. It routes the sequence to Apple's General MIDI synth in an offline engine. It does not send messages to external MIDI ports or change booth controller mappings. The queue retains the source path, title and tempo-aware duration, including 1.5 seconds of instrument release.

The first play renders a stereo 44.1 kHz CAF. Subsequent plays reuse it for the same sequence bytes and renderer version. The regular player handles seek, crossfade, EQ and visualizations. The next MIDI song can render while the current song plays. Changing the queue cancels obsolete renders.

Input limits are 8 MiB, 256 tracks, 500,000 events and 30 minutes per song. The cache uses up to 768 MiB under ~/Library/Caches/TuneMender/MIDI and evicts the least recently used renders first. Insufficient disk space, damaged sequences and unavailable instruments produce playback errors.

## Movies

The movie opens in a resizable window. Double-click the picture or use the full screen button. Use the waveform menu to switch tracks. Each track has a stable stream index, even when two tracks share a language or have no language tag. Closing the window stops the movie and retains the queue.

Use the captions menu to choose embedded text, an adjacent file such as Film.en.srt or Film.vtt, or another SRT or WebVTT file. Choose Off to hide the text. A positive delay shows it later. The menu also changes the size. Supported encodings include UTF-8, UTF-16 with a byte order mark and Windows-1252. The reader limits text to 4 MiB and 50,000 cues. Image-based subtitles are unsupported.

AVFoundation reads the picture and decodes the selected MP4 soundtrack when its track ID is available. For unsupported files the bundled, network-disabled FFmpeg helper scales to a maximum of 1280 × 720, uses up to two decoder threads and converts presentation timestamps to 30 frames per second. The helper also enumerates streams, extracts text and decodes audio that the system cannot read. Only the chosen audio stream reaches the regular engine at 48 kHz. A movie without audio uses silent samples. There is only one output and one clock. Frames follow the engine sample position across pauses, seeks, speed changes and output recovery. A movie never participates in an audio crossfade. Unknown movie durations and durations over 48 hours are rejected.

## Reproducing the checks

Run `./scripts/build-ffmpeg.sh` first. Use `./scripts/test-media.sh` with a full development FFmpeg on PATH to generate temporary original fixtures. Only the restricted helper and AVFoundation are used by the playback tests. Set `TUNEMENDER_MEDIA_GUI=1` to also open a muted debug application in a temporary profile. It exercises pause, seek, track switching, subtitle selection, queue advance and closing a movie. The script removes its temporary clips on exit. The release checker also verifies the helper's codecs, filters, network configuration, signature, libraries and notices.

| Container | Picture | Rate | Audio | Text |
| --- | --- | --- | --- | --- |
| MP4 | H.264 | 24000/1001 | AAC | mov_text |
| MKV | H.264 | 30 | AAC | SubRip |
| AVI | MPEG-4 Part 2 | 25 | MP3 | — |
| WebM | VP9 | 30000/1001 | Opus | WebVTT |
| WMV | WMV2 | 24 | WMA v2 | — |
| MP4 | H.264, rotated 90° | 24000/1001 | Silent | — |

The first five fixtures carry three tracks with 440, 880 and 440 Hz tones. The tests count cycles after seeking and check frame timestamps and dimensions. A separate 29.97 Hz fixture changes from black to white at the 30-minute mark. The automated test samples that transition and checks drift against an audio clock across common frame rates. It does not replace a real-time test with speakers.

For a hardware check, mix a song and two movies in the queue. Pause, seek, switch between the two matching language tags and change the output device. Sleep and wake the Mac. Check lip sync, a single audible source on advance, and that closing the window leaves the queue available.
