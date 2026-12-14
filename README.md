<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/banner-dark.png">
    <img src="assets/banner-light.png" alt="TuneMender" width="640">
  </picture>
</p>

<p align="center"><strong>A music player, DJ booth and visualizer for macOS.</strong></p>

TuneMender brings the music you own into one library, across your Mac, external drives and mounted network shares. Browse albums in the main window or keep a small player on your desktop with a favorite Winamp Classic skin.

Mix a set on two decks, record it and send live visuals to a second screen. When you want music away from the Mac, prepare a copy for a portable player, USB drive or car stereo. Playing and transferring leave your originals untouched. A separate MP3 tag editor asks before changing an original.

> TuneMender is in early development. Expect rough edges.

<p align="center"><img src="assets/screenshots/player.png" alt="The collection, the queue and the player" width="820"></p>

## Start listening

1. **Open TuneMender** from its icon. Choose the main window or the mini player on first launch. You can change this in **Settings › General**. The mini player stays above other windows by default. Right-click its title bar to turn **Keep above other windows** off.
2. **Play straight from Finder.** Right-click a supported audio file and choose **Open With › TuneMender**. Use **Services › Play with TuneMender** for a selection or folder, or **Add to TuneMender's Queue** to keep the current track playing. You can also drop a folder on the Dock icon.
3. **Choose a visualization.** While music plays, press **V** in the main window to open the large player, then **S** to browse scenes and presets. Press **F** for full screen.

If TuneMender is closed, **Open With** starts the mini player and plays your selection. If you have not chosen a startup window yet, TuneMender will ask the next time you launch it from its icon.

## Features

### Listen

- **One collection across drives.** Add folders from your Mac, external drives and mounted NAS shares. TuneMender recognizes a drive even when its mount point changes.
- **Browse it your way.** Albums, Artists, Genres, Years, Folders and Composers, with search, favorites, a listening history and lyrics.
- **A queue you change as it plays.** Play next, add to the queue, reorder, shuffle, repeat, and undo or redo your edits of the queue with ⌘Z and ⇧⌘Z. By default, the last session comes back, paused, when TuneMender opens normally.
- **Bookmarks and global shortcuts.** Bookmark a queue selection, reopen a saved track or keep a web link handy. Enable system-wide player controls in Settings › General to change tracks while another app has focus.
- **Playlists.** Make your own, import M3U, PLS, XSPF, WPL and ASX files (with the tracks found in the collection), and export any of them as an M3U8 file. Tracks in the folder where it is saved, or below it, are written relative to it, so the playlist keeps working wherever that folder goes; the others keep their place on this Mac.
- **Nearly every format.** MP3, AAC, Apple Lossless, FLAC, WAV, AIFF and CAF; Ogg Vorbis, Opus, WMA, Monkey's Audio, WavPack, DSD and more through the bundled ffmpeg; albums kept as one file with a CUE sheet; console music (NSF, SPC, GBS, VGM…) and tracker modules (MOD, XM, S3M, IT…).
- **Listen over the LAN.** Browse UPnP and DLNA music servers or scan a QR code to [control playback from a phone](docs/097-remote.md). Approve the phone on the Mac, then type or dictate a title, artist or album with your keyboard. Play a song or add it to the queue. The experimental remote uses unencrypted HTTP. Use it only on a trusted home network.
- **File Info.** Compare ID3v1 and ID3v2 side by side, save a new MP3 copy or confirm an edit of a local original with a backup and undo.
- **Shape the sound.** A ten-band equaliser with a preamp, presets and your own presets, and a setting that can be kept for each album or genre. Choose track or album loudness, optional peak-limited boost and the Enhancer for speakers or headphones. Balance, mono, speed and pitch, night listening, a room around the music, crossfeed for headphones, protection from distortion, and even volume from ReplayGain, R128 or iTunNorm tags, or measured.
- **Everyday comforts.** Sleep timer, stop after this track, an A–B loop, a pause when the headphones are unplugged, long tracks that resume where they were left, media keys and Now Playing, a player in the menu bar, the album cover on the Dock icon, and, if you want them, a notification for each new track while TuneMender is in the background.

### The mini player and Classic skins

- **A desktop player.** Keep the main window closed while you listen. Dock the queue, equaliser, cover, lyrics, sleep timer, Studio and Enhancer on any side or move them independently. Import MacAmp HD `.msz` skins or a local skin pack. Click the Dock icon to bring the library back.
- **Classic skins.** The mini player can wear the `.wsz` skins made for the skinnable players of the late 1990s, such as Winamp 2: its main window, equaliser and playlist, with their buttons, sliders, fonts and shapes, in eight sizes from 0.5× to 4× (from 1× on a screen that is not Retina). Skins are read as pictures: nothing in a skin is ever run. A built-in skin is always there; tens of thousands more are online, for example in [the Winamp Skin Museum](https://skins.webamp.org/).

### Watch

- **Movies and MIDI.** Open MP4, MKV, AVI, WebM and WMV files, select an audio track and add subtitles. Play MID, MIDI, KAR and RMI songs through the Mac’s General MIDI synthesizer.
- **Over 140 native Metal scenes** react to the player or the live mix. Show the same image on several screens or give each screen its own scene. Control the screens from the booth.
- **MilkDrop (projectM), GOOM and AVS.** Press **S** in the large player or in full screen. Try three original MilkDrop presets, eight GOOM effects and 35 classic AVS presets, or [add your own files](docs/player.md#milkdrop-goom-and-avs). The music keeps playing if an engine stops.
- **Visualization Studio.** Search presets, assign AVS shortcuts, turn GOOM into a rotating cube, try Sharp Retina for MilkDrop and import local packs and textures.
- **Write your own.** A native Metal visualization is one small text file with a few lines of header and one function. The guide takes you from nothing to a moving picture in ten minutes.

<p align="center"><img src="assets/screenshots/visualization.png" alt="A visualization moving with the sound" width="820"></p>

### Mix

- **A booth with two decks**, a mixer, effects, pads, a microphone, and pre-listening in headphones on a second output, or on one output with a Y cable that splits left and right.
- **As simple or as complete as you want.** A simple mode goes from one track to the next, by hand or automatically: on the beat when both tempos are known and close enough, with a plain fade otherwise. An advanced mode has tempo and sync, keys and harmonic mixing, marks, loops and beat jumps, scratching, the recording of the mix with its track list, and MIDI controller support. A guide inside the booth explains every part of it.
- **Dress it your way.** A [booth skin](docs/skins.md) is a small text file that sets the colours, the style of the controls and how the booth is laid out.

<p align="center"><img src="assets/screenshots/mixing.png" alt="The mixing booth in advanced mode: two decks, the mixer and the tracks up next" width="820"></p>

### Take it anywhere

- **Send albums to an SD card, a USB stick or a portable player**, as a plain copy or prepared for what will play them.
- **A profile per drive** for picky players (a car stereo, an old portable player): formats they do not read are converted to MP3, covers are resized and embedded, tags are completed, folders and files are renamed (`01 - Title.mp3`), junk files are removed. Each step can be turned off, and each drive keeps its own choice.
- **Check a drive** album by album: TuneMender reports what its player will get wrong (a missing cover, one that is too large or differs from track to track, missing tags, a format it does not play) and fixes what it can in one click, after you confirm; an album for which no cover can be found is left for you to complete by hand. You can look up missing information and covers through MusicBrainz and the Cover Art Archive.
- **It stays inside the music.** On a disk that holds other things, you choose the music folder: nothing is read, cleaned or deleted outside it.

<p align="center"><img src="assets/screenshots/drive.png" alt="A drive opened for the first time: what will play it is asked once" width="820"></p>

## Principles

- **Playing and sending leave your files untouched.** What a player needs is done on the copy sent to its drive. Files change only when you ask for it: the repairs of a drive you check change the files on that drive (a converted file replaces its original there), after you confirm them; albums are deleted only on explicit request, after confirmation.
- **Nothing is removed without asking.**
- **Online lookups send an album's title and artist**, to musicbrainz.org, then the identifier of the album found, to musicbrainz.org and coverartarchive.org, with the application's name and the contact you may give in Settings. No file and no listening history is sent. A search you start goes out at once; the completion of albums before they are sent to a drive waits until you agreed once, and can be turned off.
- **Optional lyric searches** send track metadata and duration to LRCLIB. Automatic lookup, network discovery, global shortcuts and the remote start off. Local builds without an update feed make no update checks.
- **Use presets from trusted sources.** A Classic skin is read as pictures. Native scenes draw in Metal. MilkDrop, GOOM and AVS run in a separate process to contain crashes. It does not provide a security sandbox.

## Guides

| Guide | What it covers |
|---|---|
| [The player](docs/player.md) | The collection, the queue, playlists, lyrics, the equaliser and sound settings, the mini player, keys |
| [Mini player modules](docs/097-modules.md) | Docking, lyrics, timers and HD packs |
| [Studio](docs/097-studio.md) | GOOM, MilkDrop and AVS controls and local packs |
| [Web remote](docs/097-remote.md) | QR pairing, playback controls, search and keyboard dictation |
| [Music servers](docs/097-servers.md) | Discover and play music from a NAS |
| [Movies and MIDI](docs/097-media.md) | Formats, track selection, captions and test matrix |
| [Classic skins](docs/classic-skins.md) | Getting `.wsz` skins, the three Classic windows, the report, making a skin and its HD pictures |
| [Visualizations](docs/visualizations.md) | Writing a visualization, from the first line to the full language |
| [Distribution and updates](docs/097-distribution.md) | Developer ID signing, notarization and optional Sparkle updates |
| [The mixing booth](docs/mixing.md) | Decks, mixer, transitions, keys, effects, recording, controllers |
| [Booth skins](docs/skins.md) | Writing a skin for the booth |

## Languages

The interface follows the language of macOS, and can be set in Settings › General: English, French, Spanish, Portuguese (Portugal and Brazil), German, Italian, Polish, Dutch, Turkish, Indonesian, Czech, Romanian, Hungarian, Swedish, Danish, Norwegian Bokmål, Finnish, Japanese, Korean, Simplified and Traditional Chinese, Russian, Thai, Ukrainian, Greek and Vietnamese.

English and French are written by the author. The other translations were machine-written and not yet reviewed by native speakers: corrections are welcome, see [`scripts/l10n`](scripts/l10n/README.md).

## Requirements

To use a release: macOS 14 or later on an Apple Silicon Mac. Nothing else to install: TagLib, ffmpeg and the three visualization engines are inside the application. MilkDrop requires accelerated OpenGL 4.1.

To build it:

- Xcode command line tools (Swift 6)
- [Homebrew](https://brew.sh) packages: `brew install taglib cmake` (CMake 3.21 or later), and `brew install ffmpeg` for a development build
- for a release, also `brew install pkgconf create-dmg`, and a full Git clone (the build number is the commit count)

The first `make build` downloads verified inputs for the three engines and caches them under `vendor/`. A plain `swift build` or `swift test` needs no visualization downloads and runs with native scenes alone. See [Contributing](CONTRIBUTING.md) for offline builds.

A development build (`make build`) uses the ffmpeg of the Mac, with `libmp3lame`. It is only needed for conversions and for the formats macOS does not read: without it, those files are refused and listed.

## Build

```sh
make build                  # builds build/TuneMender.app for this Mac
open build/TuneMender.app
make release                # output/TuneMender-<version>.zip, .dmg and -third-party-sources.zip
```

A release embeds a TagLib and an ffmpeg built by the project for macOS 14, so it runs on a Mac where nothing else is installed. [`scripts/build-taglib.sh`](scripts/build-taglib.sh) builds the TagLib version the application is linked against; [`scripts/build-ffmpeg.sh`](scripts/build-ffmpeg.sh) downloads the sources of FFmpeg, LAME, Game Music Emu and libopenmpt, checks them, and builds one static program limited to what TuneMender needs. `make release` then checks every binary inside, the ffmpeg and the licences (`scripts/check-ffmpeg.sh`), and gathers the source archives of that free software with the scripts that build them (`scripts/third-party-sources.sh`), to publish beside the release. The first build takes a few minutes and is kept in `vendor/`.

A release is signed ad hoc and not notarized: on another Mac, macOS blocks its first opening until you allow it in System Settings › Privacy & Security ([Apple's explanation](https://support.apple.com/en-us/102445)).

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

### Winamp compatibility

TuneMender reads Classic skins (`.wsz`) made for Winamp 2 and the Classic mode of Winamp 5. It plays MilkDrop presets (`.milk`) through [projectM](https://github.com/projectM-visualizer/projectm) and legacy AVS presets (`.avs`) through [libavs](https://github.com/grandchild/vis_avs). The 35 classic AVS presets come from Nullsoft’s published AVS sources. Thanks to [MacAmp](https://github.com/alexrel/macamp) for its macOS ports and integration work.

Windows plug-in DLLs are unsupported. Presets that need external textures, fonts or unavailable effects may look different or fail to load. See the [compatibility notes](docs/player.md#milkdrop-goom-and-avs) before importing a pack.

Winamp is a trademark of its respective owner. TuneMender is an independent project with no affiliation, sponsorship or endorsement from the Winamp trademark owner. No original Winamp skin or logo is bundled.

## License

TuneMender itself is free for any noncommercial use, under the [PolyForm Noncommercial License 1.0.0](LICENSE): you may use it, change it and share it, as long as anyone who gets a copy from you also gets these terms (or their address) and the required notice below, which is also in [NOTICE](NOTICE). Commercial use is not allowed without a written agreement from the author.

Required Notice: Copyright (c) 2026 Jean-Baptiste DEMONTE (https://github.com/jbdemonte/tunemender)

A release also ships the following free software under its own licenses. The application includes the texts, versions, modifications and source addresses in `Contents/Resources/licenses` (Settings › General › Licenses).

- [FFmpeg](https://ffmpeg.org), as a separate program built without its GPL and non-free parts: LGPL 2.1 or later;
- inside that program, [LAME](https://lame.sourceforge.io) (LGPL), [Game Music Emu](https://github.com/libgme/game-music-emu) (LGPL 2.1 or later) and [libopenmpt](https://lib.openmpt.org) (BSD 3-Clause);
- [TagLib](https://taglib.org) under LGPL 2.1 or MPL 1.1.
- [projectM 4.1.8](https://github.com/projectM-visualizer/projectm/releases/tag/v4.1.8) and GOOM 1.99.4 under LGPL 2.1, [libavs](https://github.com/grandchild/vis_avs) and its classic presets under BSD 3-Clause. The macOS ports and integration draw on [MacAmp 0.17](https://github.com/alexrel/macamp/tree/76a54046e90d14cee8db4651c9ac1cfa42317928) (MIT).

Their complete source, with the scripts that build them, is published beside each release (`TuneMender-<version>-third-party-sources.zip`). The build scripts and the TuneMenderVisual helper listed in [NOTICE](NOTICE) are under the [MIT License](third-party/build-scripts-LICENSE.txt). The archive includes patches and instructions for rebuilding offline, replacing libraries and signing your copy.

The notice of [webamp](https://github.com/captbaritone/webamp) (MIT license), whose coordinates the Classic skins reader uses, is there too, with TuneMender's own license and notice.

The ffmpeg of a release can be replaced by another one: give its path in Settings › General.
