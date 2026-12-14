# Visualization Studio

Open **Studio** in the floating player's module menu. The Studio can dock,
resize, go full screen and close independently. Its title shows the engine and
current preset. The magnifying glass searches folder and preset names. Use
the toolbar, right-click the picture or open the ellipsis menu. Studio and
the other followers share the same audio analysis, renderer and picture.
A hidden, covered or blacked-out surface stops requesting frames. Pausing
holds the picture. The booth's **All to black** includes an open Studio.

## Controls

Shortcuts are active in Studio only, outside search and text editing. System
shortcuts can intercept function keys. Use the context menu in that case.

| Engine | Keys | Action |
| --- | --- | --- |
| AVS | F1 through F12, 0 through 9 | Recall a saved preset |
| AVS | Control and a slot key | Save the last confirmed preset. Confirm replacements |
| AVS | U, Y | Next, previous |
| AVS | R, T | Toggle shuffle, toggle the name overlay |
| GOOM | F1 through F8 | Normal, Wave, Crystal Ball, Scrunch, Amulette, Water, Hypercos I and II |
| GOOM | M, keypad + and − | Toggle the cube, zoom in and out |

AVS slots hold stable catalogue identifiers. **Presets** marks missing
entries and offers a Clear action. Pick a working preset before assigning
a slot. An AVS transition takes two playing seconds.

In **Studio → Settings**, choose the cycle and shuffle policy separately for
MilkDrop and AVS. **Follow player** inherits the player's settings. Other
cycle choices are Never, At each track, and After 1 to 3,600 playing seconds.
Manual changes reset the countdown. Independent scene panels keep their own
cycles.

GOOM offers flat and Metal cube views, CinemaScope, camera reset and distance.
The cube uses a depth buffer and a shared offscreen pass. Flat rendering
remains available if Metal fails. Choose automatic sizing or 240–800 by
160–600 pixels, and 5–30 fps or the 60 Hz ceiling.

**Sharp Retina** follows the largest visible backing surface up to 2560 × 1440.
Above 1280 × 720, the target cadence drops to 30 fps, and above 1920 × 1080
it drops to 15 fps. Memory pressure or sustained slow rendering switches
back to adaptive resolution. Toggle the setting off and on to retry. The
default adaptive caps remain 1280 × 720 with one view and 960 × 540 with
multiple views.

## Local collections

Use **Import Files/Folder** for local presets, a folder, or a ZIP. Use
**Install Pack** to select the original MacAmp plugins-0.17 ZIP for the
selected engine. The Guide link opens the publisher's page in your browser.
TuneMender checks the complete ZIP digest and preset count. It neither fetches
nor bundles either collection. The [Cream of the Crop notice](https://github.com/projectM-visualizer/presets-cream-of-the-crop/blob/master/LICENSE.md)
assumes public-domain status. The Winamp archive includes no redistribution
grant. Use only material you are entitled to use and presets you trust.

| MacAmp guide | ZIP | Count | SHA-256 |
| --- | --- | ---: | --- |
| [Cream of the Crop](https://github.com/alexrel/macamp/blob/76a54046e90d14cee8db4651c9ac1cfa42317928/guide/plugins/milkdrop-presets.md) | MacAmp-MilkDrop-Presets-CreamOfTheCrop.zip | 9,795 | ed0509ca35ef5aa9aac6a42ccd0491b7a788c2c432d6d513a73c88d0b1d123f4 |
| [Winamp 2.95](https://github.com/alexrel/macamp/blob/76a54046e90d14cee8db4651c9ac1cfa42317928/guide/plugins/avs-presets.md) | MacAmp-AVS-Presets-Winamp295.zip | 112 | 8c45fa9e2b510c1a61f8c443889ed067a5a8252c8e74a8a8a3687235ecf32925 |

Both archives store presets below a MacAmp plugin's Contents/Resources.
TuneMender imports data only. It skips unrelated binaries and preserves
theme subfolders. Each completed import appears in a new directory under the
user's MilkDrop or AVS directory. Cancel before publication to discard the
staging area. Removal compares SHA-256 receipts and leaves edited and added
files alone. A cancelled removal can be resumed.

The import limits are 64 MiB per archive, 256 MiB expanded, 8 MiB per entry
and 2 MiB per preset. The catalogue allows 20,000 presets, 100,000 entries
and 32 levels per root. Each top-level MilkDrop folder is a separate texture
namespace. Place JPEG and PNG images there or in subfolders. Names must be
unique within a pack, including across file extensions and case, using ASCII
letters, digits, spaces, underscores or hyphens. Refresh after changing a
texture. Missing, ambiguous and invalid images are skipped while rendering.

## Verification

The TMV2 protocol adds the GOOM cinema flag and MilkDrop texture records.
A preset can supply at most eight decoded images up to 2048 pixels per side,
with a 16 MiB combined payload limit including names and dimensions. Image
decoding runs off the main thread. The worker receives only validated names,
dimensions and RGBA pixels. AVS file access remains disabled. The helper is
a separate process and does not provide a security sandbox.

Run the following checks on a Mac with a graphical session.

    swift test --filter 'VisualEngineTests|VisualStudioTests|ClassicArchiveTests'
    ./scripts/build-visual-engines.sh
    ./scripts/check-visual-engines.sh
    python3 -B scripts/test-visual-engines.py vendor/visual-engines

Use the source ZIP's README for offline rebuild and replacement instructions.
Keep projectM.patch and textures.patch together. For a DEBUG benchmark, add
TUNEMENDER_CUBE=1 for GOOM or TUNEMENDER_SHARP=1 for projectM to the existing
visualization benchmark. TUNEMENDER_SIMULATE_6K=1 requests a simulated 6016 ×
3384 surface. Compare the same audio, preset and follower count in each run.

### Measured on 14 December 2026

A separate DEBUG bundle and temporary profile played a generated 48 kHz stereo
WAV. Studio and a panel followed the same picture. Each run used one helper
and two visible consumers, a simulated 6016 × 3384 display and a five-second
measurement after startup. CPU is the mean of process samples taken at 250 ms
intervals. RSS is the highest sampled value. P99 measures main-thread delay.
Both MilkDrop runs used Aurora Canal.

| Mode | Picture | fps | App / helper CPU % | App / helper RSS MiB | P99 ms |
| --- | --- | ---: | --- | --- | ---: |
| GOOM flat | 800 × 450 | 58 | 31.1 / 12.9 | 198.6 / 20.9 | 8.6 |
| GOOM cube | 800 × 450 | 60 | 28.8 / 12.7 | 197.0 / 20.7 | 1.4 |
| MilkDrop adaptive | 960 × 540 | 60 | 31.0 / 14.7 | 206.3 / 49.8 | 1.6 |
| MilkDrop sharp | 2560 × 1440 | 15 | 33.1 / 11.0 | 260.8 / 77.0 | 10.3 |
| AVS | 640 × 360 | 60 | 22.9 / 6.7 | 186.5 / 13.1 | 1.3 |

The flat and adaptive rows use the 096 working sizes. Relative to the
adaptive run, sharp rendering used 54.5 MiB more app RSS and 27.2 MiB more
helper RSS. The flat run had one main-thread delay of 121 ms during a
concurrent build. In an earlier pass its peak was 19 ms and it reached
60 fps. Short samples are sensitive to machine load. The audio engine's
playback position advanced 5.61–5.63 seconds between probes spaced about
5.6 seconds apart in every mode. There were no renderer timeouts. This
checks playback progress only. Physical audio capture and a 6K panel were
outside this test.
