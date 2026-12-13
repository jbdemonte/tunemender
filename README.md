<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/banner-dark.png">
    <img src="assets/banner-light.png" alt="TuneMender" width="640">
  </picture>
</p>

<p align="center"><strong>Play it. Mix it. Watch it. Take it anywhere.</strong></p>

TuneMender is a music player for macOS, made for the music you own. It plays your collection wherever it lives (on the Mac, on an external drive, on a NAS), in a full window or in a mini player that can wear the classic skins of the late 1990s. It shows the music moving on screen, mixes it on two decks like a DJ booth, and sends it to whatever will play it away from the Mac: an SD card, a USB stick, a car stereo, an old portable player.

It works on the files you already have and never changes them.

> Status: early; expect rough edges.

<p align="center"><img src="assets/screenshots/player.png" alt="The collection, the queue and the player" width="820"></p>

## Features

### Listen

- **One collection over several places.** A NAS, an external drive and a folder on the Mac form one collection. A place is recognized by the medium it lives on, so it is found again when its mount point changes.
- **Browse it your way.** Albums, Artists, Genres, Years, Folders and Composers, with search, favorites, a listening history and lyrics.
- **A queue you change as it plays.** Play next, add to the queue, reorder, shuffle, repeat, and undo or redo any change with ⌘Z and ⇧⌘Z. The last session comes back at the next launch.
- **Playlists.** Make your own, import M3U, PLS, XSPF, WPL and ASX files, and export any of them as M3U for other players and car stereos.
- **Nearly every format.** MP3, AAC, Apple Lossless, FLAC, WAV, AIFF and CAF; Ogg Vorbis, Opus, WMA, Monkey's Audio, WavPack, DSD and more through the bundled ffmpeg; albums kept as one file with a CUE sheet; console music (NSF, SPC, GBS, VGM…) and tracker modules (MOD, XM, S3M, IT…).
- **Shape the sound.** A ten-band equaliser with a preamp, presets and your own presets, and a setting that can be kept for each album. Balance, mono, speed and pitch, night listening, a room around the music, crossfeed for headphones, protection from distortion, and even volume from ReplayGain, R128 or iTunNorm tags, or measured.
- **Everyday comforts.** Sleep timer, stop after this track, an A–B loop, a pause when the headphones are unplugged, long tracks that resume where they were left, media keys and Now Playing, a player in the menu bar, the album cover on the Dock icon, a notification for each new track.

### The mini player and Classic skins

- **A mini player of its own.** Detach the player from the window: it becomes a small player with its queue and its equaliser docked beside it, and stays above other windows if you want it to. The main window can go away entirely while the music plays.
- **Classic skins.** The mini player can wear the `.wsz` skins made for the skinnable players of the late 1990s, such as Winamp 2: its main window, equaliser and playlist, with their buttons, sliders, fonts and shapes, at any size from 0.5× to 4×. Skins are read as pictures: nothing in a skin is ever run. A built-in skin is always there; tens of thousands more are online, for example in [the Winamp Skin Museum](https://skins.webamp.org/).

### Watch

- **Visualizations that move with the sound**, in the player, in full screen, or in their own windows on other screens. About a hundred and forty come with the app, and they can be led from the mixing booth while you mix.
- **Write your own.** A visualization is one small text file: a few lines of header and one function. The guide takes you from nothing to a moving picture in ten minutes.

<p align="center"><img src="assets/screenshots/visualization.png" alt="A visualization moving with the sound" width="820"></p>

### Mix

- **A booth with two decks**, a mixer, effects, pads, a microphone, and pre-listening in headphones on a second output, or on one output with a Y cable.
- **As simple or as complete as you want.** A simple mode goes from one track to the next on the beat, by hand or automatically. An advanced mode has tempo and sync, keys and harmonic mixing, marks, loops and beat jumps, scratching, the recording of the mix with its track list, and a MIDI controller. A guide inside the booth explains every part of it.
- **Dress it your way.** A [booth skin](docs/skins.md) is a small text file that sets the colours, the style of the controls and how the booth is laid out.

<p align="center"><img src="assets/screenshots/mixing.png" alt="The mixing booth in advanced mode: two decks, the mixer and the tracks up next" width="820"></p>

### Take it anywhere

- **Send albums to an SD card, a USB stick or a portable player**, as a plain copy or prepared for what will play them.
- **A profile per drive** for picky players (a car stereo, an old portable player): formats they do not read are converted to MP3, covers are resized and embedded, tags are completed, folders and files are renamed (`01 - Title.mp3`), junk files are removed. Each step can be turned off, and each drive keeps its own choice.
- **Check a drive** album by album: TuneMender reports what its player will get wrong (a missing cover, one that is too large or differs from track to track, missing tags, a format it does not play) and fixes it in one click. Missing data is looked up online through MusicBrainz and the Cover Art Archive.
- **It stays inside the music.** On a disk that holds other things, you choose the music folder: nothing is read, cleaned or deleted outside it.

<p align="center"><img src="assets/screenshots/drive.png" alt="A drive opened for the first time: what will play it is asked once" width="820"></p>

## Principles

- **Your collection is never modified.** Everything is done on the copy sent to a drive. The only exception is deleting albums, on explicit request and after confirmation.
- **Nothing is removed without asking.**
- **Online lookups send only an album's title and artist**, to musicbrainz.org, and only after you agreed once. The option can be turned off.
- **Skins and visualizations cannot reach your files or the network.** A Classic skin is read as pictures; a visualization only draws.

## Guides

| Guide | What it covers |
|---|---|
| [The player](docs/player.md) | The collection, the queue, playlists, lyrics, the equaliser and sound settings, the mini player, keys |
| [Classic skins](docs/classic-skins.md) | Getting `.wsz` skins, the three Classic windows, the report, making a skin and its HD pictures |
| [Visualizations](docs/visualizations.md) | Writing a visualization, from the first line to the full language |
| [The mixing booth](docs/mixing.md) | Decks, mixer, transitions, keys, effects, recording, controllers |
| [Booth skins](docs/skins.md) | Writing a skin for the booth |

## Languages

The interface follows the language of macOS, and can be set in Settings › General: English, French, Spanish, Portuguese (Portugal and Brazil), German, Italian, Polish, Dutch, Turkish, Indonesian, Czech, Romanian, Hungarian, Swedish, Danish, Norwegian Bokmål, Finnish, Japanese, Korean, Simplified and Traditional Chinese, Russian, Thai, Ukrainian, Greek and Vietnamese.

English and French are written by the author. The other translations were machine-written and not yet reviewed by native speakers: corrections are welcome, see [`scripts/l10n`](scripts/l10n/README.md).

## Requirements

To use a release: macOS 14 or later on an Apple Silicon Mac. Nothing else to install: TagLib and ffmpeg are inside the application.

To build it:

- Xcode command line tools (Swift 6)
- [Homebrew](https://brew.sh) packages: `brew install taglib`, and `brew install ffmpeg` for a development build

A development build (`make build`) uses the ffmpeg of the Mac, with `libmp3lame`. It is only needed for conversions and for the formats macOS does not read: without it, those files are refused and listed.

## Build

```sh
make build                  # builds build/TuneMender.app for this Mac
open build/TuneMender.app
make release                # output/TuneMender-<version>.zip and .dmg (needs: brew install create-dmg)
```

A release embeds TagLib and an ffmpeg built by [`scripts/build-ffmpeg.sh`](scripts/build-ffmpeg.sh), so it runs on a Mac where nothing else is installed. That script downloads the sources of FFmpeg and LAME, checks them, and builds one static program limited to what TuneMender needs. `make release` then checks it (`scripts/check-ffmpeg.sh`). The first build takes about a minute and is kept in `vendor/`.

A release is signed ad hoc and not notarized: on another Mac, macOS asks to confirm the first opening.

## Test

```sh
make test
```

The tests never touch a real drive or collection: everything runs in temporary folders, and online services are simulated.

## Command line

A small `tunemender` tool exposes the core without the interface:

```sh
swift run tunemender scan <path> [--json] [--convert]
swift run tunemender fix <path> [--all] [--dry-run] [--convert]
swift run tunemender import <destination> <files or folders…> [--dry-run]
swift run tunemender library <folder> [index file] [--check] [--quick]
```

## Layout

| Path | What |
|---|---|
| `Sources/TuneMenderCore` | Scanning, fixing, importing, the collection, online lookups — no interface |
| `Sources/TuneMenderApp` | The SwiftUI app |
| `Sources/tunemender` | The command line tool |
| `Sources/TagBridge` | Thin C++ bridge to TagLib |
| `Tests/TuneMenderCoreTests` | Tests of the core |
| `scripts/l10n` | Translations: one catalogue per language, and the script that builds them into the app |
| `assets/` | Icon, logos, README banners and screenshots; the originals are in `assets/source` |

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md); what changed from one version to the next is in [CHANGELOG.md](CHANGELOG.md).

## Credits

Tags are read and written with [TagLib](https://taglib.org); conversions and many formats use [FFmpeg](https://ffmpeg.org); album data and covers come from [MusicBrainz](https://musicbrainz.org) and the [Cover Art Archive](https://coverartarchive.org). The coordinates TuneMender uses to read Classic skins come from [webamp](https://github.com/captbaritone/webamp) (MIT license).

TuneMender reads the Classic skins (`.wsz`) originally made for Winamp 2 and for the Classic mode of Winamp 5. Winamp is a trademark of its owner; TuneMender is an independent project, neither affiliated with nor endorsed or sponsored by the owner of Winamp. No original Winamp skin, logo or other asset is bundled with TuneMender.

## License

TuneMender itself is free for any noncommercial use, under the [PolyForm Noncommercial License 1.0.0](LICENSE): you may use it, change it and share it, as long as the license and the notice of its author ([NOTICE](NOTICE)) go with every copy. Commercial use is not allowed without a written agreement from the author.

Required Notice: Copyright (c) 2026 Jean-Baptiste DEMONTE (https://github.com/jbdemonte/tunemender)

A release also ships free software, unmodified, each under its own license; their texts, versions and source addresses are in the application (`Contents/Resources/licenses`, or Settings › General › Licenses):

- [FFmpeg](https://ffmpeg.org), as a separate program built without its GPL and non-free parts: LGPL 2.1 or later;
- inside that program, [LAME](https://lame.sourceforge.io) (LGPL), [Game Music Emu](https://github.com/libgme/game-music-emu) (LGPL 2.1 or later) and [libopenmpt](https://lib.openmpt.org) (BSD 3-Clause);
- [TagLib](https://taglib.org): LGPL 2.1 or MPL 1.1.

The notice of [webamp](https://github.com/captbaritone/webamp) (MIT license), whose coordinates the Classic skins reader uses, is there too, with TuneMender's own license and notice.

The ffmpeg of a release can be replaced by another one: give its path in Settings › General.
