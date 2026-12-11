<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/banner-dark.png">
    <img src="assets/banner-light.png" alt="TuneMender" width="640">
  </picture>
</p>

<p align="center"><strong>Fix your music. Enjoy the ride.</strong></p>

TuneMender is a macOS app that gets your own music ready for a car stereo that plays from an SD card or a USB stick.

Car stereos are picky. They drop covers that are too large or oddly encoded, sort tracks by file name, refuse some formats, and trip over the hidden files macOS leaves behind. TuneMender finds what your car will get wrong and fixes it.

> Status: early; expect rough edges.

<p align="center"><img src="assets/screenshots/drive.png" alt="The albums of a drive, two of them to fix, and the player" width="820"></p>

## What it does

- **Checks the drive** — an SD card, a USB stick, or any folder. Album by album, it reports what the car will display badly: a missing cover, one that is too large or differs from track to track, missing tags, formats the car does not play.
- **Fixes in one click.** Covers are normalized and embedded, tags completed, files converted to MP3, junk files removed, space freed.
- **Manages a music collection** spread over several places — a NAS, an external drive, a folder on the Mac. A place is recognized by the medium it lives on, so it is found again when its mount point changes. Browse by album, artist or genre, search everything, and listen with the built-in player.
- **Sends albums from the collection to the drive**, standardized: folders and files renamed (`01 - Title.mp3`), tags and cover completed — online through MusicBrainz and the Cover Art Archive when something is missing.
- **A profile per player** — a car stereo, a portable player: the formats it reads (anything else is converted to MP3), the largest cover, the MP3 quality, ID3v2.3 tags. Ready-made profiles are offered, and each drive gets back the one it was last prepared with.
- **Plays it.** Albums, artists, genres, your own playlists and a queue you change as it plays, shuffled or repeated, with visualizations that move with the sound.
- **Mixes it.** A booth with two decks to scratch, a mixer, effects, a microphone, pre-listening in headphones on a second output, an automatic mix on the beat, the recording of the mix, and the visualizations on the other screens led from there — in six skins.
- **Stays inside the music.** On a disk that holds other things, you choose the music folder: nothing is read, cleaned or deleted outside it. Cleaning up only touches folders that hold music, and keeps playlists, lyrics and cue sheets.

<p align="center">
  <img src="assets/screenshots/welcome.png" alt="The welcome screen: the drive, the player, the collection" width="405">
  <img src="assets/screenshots/player-settings.png" alt="The settings of a player profile" width="405">
</p>

## Principles

- **Your collection is never modified.** Everything is done on the copy sent to the drive. The only exception is deleting albums, on explicit request and after confirmation.
- **Nothing is removed without asking.**
- **Online lookups send only an album's title and artist**, to musicbrainz.org, and only after you agreed once. The option can be turned off.

## Languages

The interface follows the language of macOS, and can be set in Settings → General:

English, Français, Español, Português, Português (Brasil), Deutsch, Italiano, Polski, Nederlands, Türkçe, Bahasa Indonesia, Čeština, Română, Magyar, Svenska, Dansk, Norsk bokmål, Suomi, 日本語, 한국어, 简体中文, 繁體中文, Русский, ไทย, Українська, Ελληνικά, Tiếng Việt.

English and French are written by the author. The other translations were machine-written and not yet reviewed by native speakers: corrections are welcome, see [`scripts/l10n`](scripts/l10n/README.md).

## Requirements

To use a release: macOS 14 or later on an Apple Silicon Mac. Nothing else to install: TagLib and ffmpeg are inside the application.

To build it:

- Xcode command line tools (Swift 6)
- [Homebrew](https://brew.sh) packages: `brew install taglib`, and `brew install ffmpeg` for a development build

A development build (`make build`) uses the ffmpeg of the Mac, with `libmp3lame`. It is only needed for conversions: without it, files that need converting are refused and listed.

## Build

```sh
make build                  # builds build/TuneMender.app for this Mac
open build/TuneMender.app
make release                # output/TuneMender-<version>.zip and .dmg (needs: brew install create-dmg)
```

A release embeds TagLib and an ffmpeg built by [`scripts/build-ffmpeg.sh`](scripts/build-ffmpeg.sh), so it runs on a Mac where nothing else is installed. That script downloads the sources of FFmpeg and LAME, checks them, and builds one static program limited to what TuneMender converts: MP3, FLAC, M4A (AAC, Apple Lossless), Ogg Vorbis and Opus in, MP3 out. `make release` then checks it (`scripts/check-ffmpeg.sh`). The first build takes about a minute and is kept in `vendor/`.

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

## Visualizations

The visualizations shown while music plays are small text files anyone can write: see the guide,
[docs/visualizations.md](docs/visualizations.md) ([en français](docs/visualizations.fr.md)).

## Player

The queue beside every page, favorites and history, lyrics, M3U playlists and the settings of the player. [Player guide](docs/player.md) · [Le lecteur](docs/player.fr.md)

## Mixing

The booth, its decks, its mixer and its keys: [docs/mixing.md](docs/mixing.md) ([en français](docs/mixing.fr.md)).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md); what changed from one version to the next is in [CHANGELOG.md](CHANGELOG.md).

## Credits

Tags are read and written with [TagLib](https://taglib.org); conversions use [FFmpeg](https://ffmpeg.org); album data and covers come from [MusicBrainz](https://musicbrainz.org) and the [Cover Art Archive](https://coverartarchive.org).

## License

TuneMender itself is free for any noncommercial use, under the [PolyForm Noncommercial License 1.0.0](LICENSE): you may use it, change it and share it, as long as the license and the notice of its author ([NOTICE](NOTICE)) go with every copy. Commercial use is not allowed without a written agreement from the author.

Required Notice: Copyright (c) 2026 Jean-Baptiste DEMONTE (https://github.com/jbdemonte/tunemender)

A release also ships three pieces of free software, unmodified, each under its own license; their texts, versions and source addresses are in the application (`Contents/Resources/licenses`, or Settings › General › Licenses):

- [FFmpeg](https://ffmpeg.org), as a separate program built without its GPL and non-free parts: LGPL 2.1 or later;
- [LAME](https://lame.sourceforge.io), inside that program: LGPL;
- [TagLib](https://taglib.org): LGPL 2.1 or MPL 1.1.

The ffmpeg of a release can be replaced by another one: give its path in Settings › General.
