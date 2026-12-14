<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/banner-dark.png">
    <img src="assets/banner-light.png" alt="TuneMender" width="640">
  </picture>
</p>

<p align="center"><strong>A music player, two-deck DJ booth and live visualizer for macOS.</strong></p>

<p align="center">
  <a href="#music-library">Library</a> ·
  <a href="#mini-player-and-web-remote">Mini player &amp; remote</a> ·
  <a href="#dj-booth">DJ booth</a> ·
  <a href="#visualizations">Visualizations</a> ·
  <a href="#supported-formats">Formats</a> ·
  <a href="#build-and-test">Build</a>
</p>

TuneMender brings the music on your Mac, external drives and NAS into one library. Put on an album, keep a Classic mini player above your work and pick the next song from your phone. For a party, open the decks, record your set and send live visuals to a second screen.

<p align="center"><img src="assets/screenshots/player.png" alt="TuneMender album grid with Glass Garden playing, a four-song queue and the track waveform" width="900"></p>

<p align="center"><strong>Apple Silicon · macOS 14 or later · 27 languages · Early development</strong></p>

## Start listening

- **On first launch**, choose the main window or the mini player on first launch. Change your choice later in **Settings › General**.
- **From Finder**, right-click a song and choose **Open With › TuneMender**. To play a folder or a selection, use **Services › Play with TuneMender**. Choose **Add to TuneMender's Queue** to keep the current track playing. You can also drop a folder on the Dock icon.
- **From the keyboard**, try <kbd>V</kbd> for the large player, then <kbd>S</kbd> for the scene picker or <kbd>F</kbd> for full screen. Press <kbd>M</kbd> in the main window to open the mixing booth.

Opening a song from Finder while TuneMender is closed starts playback in the mini player. If you haven't chosen a startup window yet, TuneMender asks next time you launch it from its icon.

## Music library

- **Browse your collection** by album, artist, genre, decade, folder or composer. Search across locations, mark favorites and revisit your listening history. TuneMender recognizes a returning drive even if its mount point changes.
- **Build a queue as you listen.** Play next, append, reorder, shuffle or repeat. Undo and redo queue edits with ⌘Z and ⇧⌘Z. Reopen your last session paused at the same spot, or resume a long track later.
- **Keep playlists and bookmarks.** Import M3U, M3U8, PLS, XSPF, WPL and ASX playlists. TuneMender matches their tracks to your library. Export M3U8 with relative paths where possible. Bookmark tracks, queue selections and web links.
- **Play from a NAS.** Add a mounted share like any other folder, or enable [UPnP and DLNA discovery](docs/097-servers.md) to browse a media server directly. Search by title on servers that support it, then play or queue tracks.
- **Follow the lyrics.** TuneMender reads embedded lyrics and matching `.lrc` files. Click a timed line to jump to it. Look up missing lyrics on LRCLIB manually or enable automatic matching.

[Player guide](docs/player.md) · [Keyboard shortcuts](docs/player.md#keys) · [Music servers](docs/097-servers.md)

## Mini player and web remote

<table>
  <tr>
    <th width="60%">TuneMender Classic on the Mac</th>
    <th width="40%">Library search on a phone</th>
  </tr>
  <tr>
    <td align="center" valign="top">
      <img src="assets/screenshots/classic-player.png" alt="Built-in Classic player playing Greenhouse with a live spectrum" width="550"><br>
      <img src="assets/screenshots/classic-equaliser.png" alt="Docked Classic equaliser with ten frequency bands and a preamp" width="550"><br>
      <img src="assets/screenshots/classic-playlist.png" alt="Docked Classic playlist with four tracks from Glass Garden" width="550">
    </td>
    <td align="center" valign="top">
      <img src="assets/screenshots/web-remote.png" alt="Web remote showing playback controls and results for Mira with play and queue buttons" width="360">
    </td>
  </tr>
</table>

### Build your desktop player

Close the library and keep the music playing. The mini player stays on top by default. Right-click its title bar to change that, or click the Dock icon to bring the library back.

- **Arrange the windows.** Snap the queue, equaliser, cover, lyrics, sleep timer, Studio and Enhancer to any side of one another. Move the group together or detach a window. TuneMender remembers the layout.
- **Choose a skin.** Use TuneMender's own Classic skin or import Winamp Classic `.wsz` skins, MacAmp HD `.msz` skins and local HD packs. Preview skins, switch from the player, scale up to 4× and use the skin's custom or animated cursors.
- **Control music from other apps.** Use media keys, Now Playing, the menu bar or configurable global shortcuts. Show album art on the Dock icon and optionally announce track changes with notifications.

[Mini player modules](docs/097-modules.md) · [Classic skin guide](docs/classic-skins.md) · [Winamp Skin Museum](https://skins.webamp.org/)

### Pick the next song from your phone

Open **Settings › Local network** on the Mac, enable **Web remote** and scan the QR code. You can also open the displayed address and enter the eight-digit code. Compare the six digits on both screens and approve the device on the Mac. The invitation expires in two minutes. You can revoke each device separately.

Search the library or queue by title, artist or album. Type or dictate a search with your phone’s keyboard, then tap **▶** to play now or **＋** to add to the queue. Reorder tracks, seek, change volume and balance, or adjust the ten-band equaliser. Audio stays on the Mac.

> **Use the [experimental web remote](docs/097-remote.md) only on a trusted home network.** The phone connects directly to the Mac over unencrypted HTTP. Anyone who intercepts traffic could read searches, track details and codes or control playback.

## Sound and playback

| Control | What you can do |
| --- | --- |
| Equaliser | Adjust ten bands and a preamp, save custom presets and recall curves by album or genre. An album setting takes priority. |
| Loudness | Choose Off, Track or Album. Read ReplayGain, R128 or Sound Check tags, measure untagged music and optionally boost quiet tracks when peak levels allow. |
| Enhancer | Adjust fidelity, ambience, stereo width, dynamic boost and bass for speakers or headphones. |
| Listening | Set balance, mono, speed, pitch, room sound, headphone crossfeed and night listening. Peak protection helps prevent distortion. Choose a separate output and pause when headphones disconnect. |
| Timing | Crossfade for 1–12 seconds, keep album tracks together, loop an A–B passage or stop after a track. Set a sleep timer to pause, fade out or stop. |

## DJ booth

<p align="center"><img src="assets/screenshots/mixing.png" alt="Advanced mixing booth with two waveforms, decks A and B, a crossfader and the track browser" width="900"></p>

Load a track on **A**, cue the next one on **B**, then click **Mix to B**. Simple mode can take care of the transition, matching the beat when the tempos are close enough and fading otherwise. Switch to Advanced for hands-on control.

- **Plan a set.** Analyze BPM and musical key, find compatible tracks on the Camelot wheel and build a separate list for each deck.
- **Perform live.** Sync tempo, lock pitch, scratch, set cue points, loop and jump by beats. Mix with filters, effects, sample pads, a microphone and a MIDI controller.
- **Cue in headphones** using a second audio output or a split stereo cable. Monitor the room mix and control projected visuals from the booth.
- **Record the mix** as M4A, WAV or FLAC where supported, with a timed track list and CUE sheet. Turn a past set into a playlist.
- **Customize the booth.** Choose from 14 looks or write a `.tmskin` file to change colors, controls and layout.

[Mixing guide](docs/mixing.md) · [MIDI controllers](docs/mixing.md#a-controller) · [Design a booth skin](docs/skins.md)

## Visualizations

Explore **141 native Metal scenes** and three classic visualization engines. Search by name, hover over a native scene in Settings to preview it, or open the dockable Studio to switch presets while the music plays.

| MilkDrop · projectM | GOOM | Advanced Visualization Studio (AVS) |
| :---: | :---: | :---: |
| ![Aurora Canal showing turquoise and violet waves](assets/screenshots/milkdrop.png) | ![GOOM drawing gold and green trails](assets/screenshots/goom.png) | ![The New Taste AVS preset drawing orange and purple beams](assets/screenshots/avs.png) |
| 3 original presets, custom textures and Sharp Retina rendering | 8 effects, flat and rotating cube views, zoom and CinemaScope | 35 classic presets, assignable hotkeys and two-second dissolves |

<p align="center"><img src="assets/screenshots/visualization.png" alt="A native Metal spectrum with colored bars and peak markers across a full screen" width="900"></p>

- **Run a light show.** Follow the player or live DJ mix on several screens, or give each panel its own native scene. Change presets on a timer or at track boundaries, shuffle them and black out the screens from the booth.
- **Bring your own presets.** Import local `.milk` and `.avs` files, folders or ZIPs. Studio recognizes the 9,795-preset *Cream of the Crop* and 112-preset *Winamp 2.95 AVS* packs. Supply the archives separately.
- **Create a scene.** Edit a `.tmviz` text file and watch the picture update as you save. Use the waveform, spectrum, beat and playback levels in your own designs.

If a classic engine stops, TuneMender returns to Metal and keeps the music playing.

[Studio controls and packs](docs/097-studio.md) · [Write a visualization](docs/visualizations.md)

## Supported formats

| Media | Examples |
| --- | --- |
| Music | MP3, AAC, M4A, ALAC, FLAC, WAV, AIFF, CAF, Ogg Vorbis, Opus, WMA, Monkey's Audio, WavPack, DSD and more |
| Albums and long recordings | CUE sheets expose individual tracks with their own titles and seek positions. M4B and other long tracks can resume where you left off. |
| Console and tracker music | NSF, NSFE, SPC, GBS, VGM, MOD, XM, S3M, IT and more |
| MIDI | MID, MIDI, KAR and RMI through the Mac's General MIDI synthesizer |
| Video | MP4, MKV, AVI, WebM and WMV with audio track selection, embedded text subtitles and external SRT or WebVTT files |

Open movies explicitly from Finder or a playlist. Mix songs, MIDI files and movies in one queue. Watch in a separate window or full screen, switch soundtracks and adjust subtitle size and timing. Automatic music scans skip movies.

[Audio formats](docs/player.md#other-audio-formats) · [Console and tracker support](docs/player.md#console-music-and-tracker-modules) · [Movie codecs, subtitles and MIDI](docs/097-media.md)

## Tags, artwork and portable copies

**Edit MP3 tags.** Open [File Info](docs/player.md#file-info-and-sound) from the library, queue or Classic playlist to compare ID3v1 and ID3v2 side by side. Copy fields between versions, save a new file, or confirm an edit to a local original with backup and undo.

**Make a portable copy.** Send albums to a portable player, USB drive or SD card. Keep a plain copy or save a profile for each device, including older car stereos. Convert unsupported formats to MP3, resize and embed covers, complete tags and rename files using track numbers and titles. Each step is optional. Playback and transfers leave the source files untouched.

<details>
<summary>Check a drive and repair albums</summary>

<p align="center"><img src="assets/screenshots/drive.png" alt="Choosing between a plain copy and a saved playback profile for an SD card" width="820"></p>

Choose the music folder to restrict checks and repairs to that folder. Review missing tags, inconsistent or oversized covers and incompatible formats album by album. Look up missing details and artwork through MusicBrainz and the Cover Art Archive.

Confirmed repairs change files on the drive. A conversion replaces the original there. Deleting albums also requires confirmation.

</details>

## Privacy and network access

Local playback works offline. Music server discovery, the web remote, automatic lyric searches and global shortcuts start off. You can enable each independently.

- **Lyrics** searches send the artist, title, album when available and duration to LRCLIB. The file path stays on the Mac.
- **Album lookups** send the artist and album title to MusicBrainz, then the release identifier to MusicBrainz and the Cover Art Archive. Requests identify the app and include any contact you provide in Settings. Automatic completion before a transfer requires consent.
- **Skins and visualizations** come from files you choose. Classic skins are read as artwork. Use trusted presets and scenes. MilkDrop, GOOM and AVS run in a separate process to contain crashes. The process has no security sandbox.
- **Updates** are disabled in builds without a configured feed. See [distribution and updates](docs/097-distribution.md) for optional signed Sparkle updates.

## Languages

The interface follows macOS. Choose another language in **Settings › General**.

<details>
<summary>All 27 localizations</summary>

English, French, Spanish, Portuguese (Portugal and Brazil), German, Italian, Polish, Dutch, Turkish, Indonesian, Czech, Romanian, Hungarian, Swedish, Danish, Norwegian Bokmål, Finnish, Japanese, Korean, Simplified and Traditional Chinese, Russian, Thai, Ukrainian, Greek and Vietnamese.

The author wrote the English and French versions. The other translations are machine-generated and await native-speaker review. [Translation corrections are welcome](scripts/l10n/README.md).

</details>

## Build and test

TuneMender runs on **Apple Silicon Macs with macOS 14 or later**. Standalone builds include TagLib, FFmpeg and the three classic visualization engines. MilkDrop requires accelerated OpenGL 4.1.

To build from source, install the Xcode command line tools with Swift 6 and [Homebrew](https://brew.sh). Run these commands from the repository root.

```sh
brew install taglib cmake ffmpeg
make build
open build/TuneMender.app
```

The first build downloads verified visualization dependencies into `vendor/`. Use CMake 3.21 or later and an FFmpeg build with `libmp3lame` for MP3 conversion. Plain `swift build` and `swift test` work with native scenes alone.

```sh
make test
swift scripts/test-remote.swift
./scripts/build-ffmpeg.sh
./scripts/test-media.sh
```

The core tests use temporary folders and simulated online services. The WebKit test exercises the remote with sample data. The media script generates its own test clips.

<details>
<summary>Package a standalone build</summary>

Use a full Git clone so the build number can be calculated from the commit count.

```sh
brew install pkgconf create-dmg
make release
```

The `output/` directory receives the app ZIP, a DMG and a matching third-party sources ZIP. The build checks the binaries, codecs and licenses. The first run builds and caches [TagLib](scripts/build-taglib.sh) and [FFmpeg](scripts/build-ffmpeg.sh).

`make release` signs locally with an ad hoc signature. macOS may block the first launch on another Mac. See [Apple's guidance](https://support.apple.com/en-us/102445) and the separate [Developer ID and notarization workflow](docs/097-distribution.md).

</details>

<details>
<summary>Command-line tools and repository layout</summary>

```sh
swift run tunemender scan <path> [--json] [--convert]
swift run tunemender fix <path> [--all] [--dry-run] [--convert]
swift run tunemender import <destination> <files or folders…> [--dry-run]
swift run tunemender library <folder> [index file] [--check] [--quick]
```

Use `--dry-run` to preview fixes or imports. With `fix --convert`, a verified MP3 replaces the original file at the target path.

| Path | Contents |
| --- | --- |
| [TuneMenderApp](Sources/TuneMenderApp) | macOS interface, playback, DJ booth and network services |
| [TuneMenderCore](Sources/TuneMenderCore) | Library, audio processing, formats and transfer logic |
| [tunemender](Sources/tunemender) | Command-line interface |
| [TagBridge](Sources/TagBridge) | C++ bridge to TagLib |
| [Tests](Tests/TuneMenderCoreTests) | Core tests and fixtures |
| [Visualizations](Visualizations) and [Skins](Skins) | Native scenes, MilkDrop presets and booth skins |
| [scripts/l10n](scripts/l10n) | Language catalogs and build tools |
| [assets](assets) | Icons, logos, banners and screenshots |

</details>

See [Contributing](CONTRIBUTING.md) for development and offline builds, and the [changelog](CHANGELOG.md) for release notes.

## Credits

TuneMender uses [TagLib](https://taglib.org) for tags and [FFmpeg](https://ffmpeg.org) for decoding and conversion. [MusicBrainz](https://musicbrainz.org) and the [Cover Art Archive](https://coverartarchive.org) provide album metadata and artwork. [LRCLIB](https://lrclib.net) provides optional lyrics. [Webamp](https://github.com/captbaritone/webamp) provided the layout coordinates for Classic skins.

### Winamp compatibility

TuneMender reads Classic skins (`.wsz`) made for Winamp 2 and the Classic mode of Winamp 5. It plays MilkDrop presets (`.milk`) through [projectM](https://github.com/projectM-visualizer/projectm) and legacy AVS presets (`.avs`) through [libavs](https://github.com/grandchild/vis_avs). The 35 classic AVS presets come from Nullsoft’s published AVS sources. Thanks to [MacAmp](https://github.com/alexrel/macamp) for its macOS ports and integration work.

Windows plug-in DLLs are unsupported. Presets that need external textures, fonts or unavailable effects may look different or fail to load. See the [compatibility notes](docs/player.md#milkdrop-goom-and-avs) before importing a pack.

Winamp is a trademark of its respective owner. TuneMender is an independent project with no affiliation, sponsorship or endorsement from the Winamp trademark owner. No original Winamp skin or logo is bundled.

## License

TuneMender itself is free for any noncommercial use, under the [PolyForm Noncommercial License 1.0.0](LICENSE). You may use it, change it and share it, as long as anyone who gets a copy from you also gets these terms (or their address) and the required notice below, which is also in [NOTICE](NOTICE). Commercial use is not allowed without a written agreement from the author.

Required Notice: Copyright (c) 2026 Jean-Baptiste DEMONTE (https://github.com/jbdemonte/tunemender)

A release also ships the following free software under its own licenses. The application includes the texts, versions, modifications and source addresses in `Contents/Resources/licenses` (Settings › General › Licenses).

- [FFmpeg](https://ffmpeg.org), as a separate program built without its GPL and non-free parts (LGPL 2.1 or later).
- Inside that program, [LAME](https://lame.sourceforge.io) (LGPL), [Game Music Emu](https://github.com/libgme/game-music-emu) (LGPL 2.1 or later) and [libopenmpt](https://lib.openmpt.org) (BSD 3-Clause).
- [TagLib](https://taglib.org) under LGPL 2.1 or MPL 1.1.
- [projectM 4.1.8](https://github.com/projectM-visualizer/projectm/releases/tag/v4.1.8) and GOOM 1.99.4 under LGPL 2.1, [libavs](https://github.com/grandchild/vis_avs) and its classic presets under BSD 3-Clause. The macOS ports and integration draw on [MacAmp 0.17](https://github.com/alexrel/macamp/tree/76a54046e90d14cee8db4651c9ac1cfa42317928) (MIT).

Their complete source, with the scripts that build them, is published beside each release (`TuneMender-<version>-third-party-sources.zip`). The build scripts and the TuneMenderVisual helper listed in [NOTICE](NOTICE) are under the [MIT License](third-party/build-scripts-LICENSE.txt). The archive includes patches and instructions for rebuilding offline, replacing libraries and signing your copy.

The app also includes Webamp's MIT license notice and TuneMender's license and notice.

To use your own FFmpeg build, set its path in **Settings › General**.
