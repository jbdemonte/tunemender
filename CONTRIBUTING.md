# Contributing

Thank you for helping. TuneMender is a small project: an issue describing what your player does wrong with a file is already a contribution.

## Building and testing

```sh
brew install taglib ffmpeg cmake
make build     # build/TuneMender.app
make test      # swift test, including the check of every translation
make release   # builds its own TagLib and ffmpeg too, requires create-dmg and pkg-config
```

To change what the shipped ffmpeg reads, edit the options at the top of `scripts/build-ffmpeg.sh`; never add `--enable-gpl` or `--enable-nonfree`, which `make release` refuses.

The tests never touch a real drive or a real collection: they work in temporary folders, on the small files of `Tests/TuneMenderCoreTests/Fixtures`.

### Visual engines

`swift build`, `swift test`, the CLI and Metal scenes work independently of the external engines. Both `make build` and `make release` require Xcode command line tools, Python 3 and CMake 3.21 or later. Their first build downloads the pinned MacAmp and projectM archives over HTTPS. Only `Contents/Helpers/TuneMenderVisual` links the three replaceable libraries. The application never downloads them.

The build caches verified sources in `vendor/visual-sources` and products in `vendor/visual-engines`. It can rebuild without the network. Editing the C helper relinks it on the next build. Changing the recipe, patches, manifest or notices rebuilds the libraries. Use `FORCE=1 ./scripts/build-visual-engines.sh` to rebuild from verified sources at any time.

```sh
SOURCES=vendor/export ./scripts/build-visual-engines.sh
ARCHIVES=vendor/export FORCE=1 ./scripts/build-visual-engines.sh
./scripts/check-visual-engines.sh
./scripts/check-visual-engines.sh build/TuneMender.app
python3 -B scripts/test-visual-engines.py build/TuneMender.app
```

The last test needs a logged-in session with accelerated OpenGL 4.1. For a MacAmp update, review the licences and patches, verify the upstream archive's SHA-256, then regenerate `scripts/visual-engines/macamp.sha256` from the exact selected files, sorted by byte order. Preserve original filenames in the AVS collection. Never include downloaded preset packs or extra MacAmp resources.

For interactive measurements, use a debug bundle with a separate bundle identifier, a temporary `TUNEMENDER_DATA` folder and a test track in `TUNEMENDER_OPEN_FILES`. Set `TUNEMENDER_ENGINE` to `milkdrop`, `goom` or `avs`. An optional `TUNEMENDER_PRESET` selects a catalogue key such as `1:bundle::Aurora Canal.milk`. With the track playing, use these debug switches to measure the expanded player and two followers.

```sh
export TUNEMENDER_SIMULATE_6K=1
export TUNEMENDER_DO='vis.print;fly.show;vis.large:1;vis.panel:player;vis.panel:booth;wait:1;vis.print;measure.scenes:4;vis.print;vis.panel:close'
```

Compare the two final frame and drop counts. Check that three views share one `TuneMenderVisual` process and sample CPU and resident memory for both processes. The simulation uses the aspect ratio of a 6016 × 3384 display for the renderer. Compositing still uses the physical screen.

Publish the source zip alongside the app. It includes the MIT helper, scripts, licence notices, patches and instructions for rebuilding from the extracted `sources/` without a checkout, replacing individual libraries and signing the local copy. Check all three `ARCHIVES=sources` commands in its `README.txt` before publishing a dependency change.

## Rules the code keeps

- **The collection is never written to.** Everything is done on the copy that goes to the drive.
- **Nothing is deleted or converted in place without a confirmation** that says what will happen.
- **Nothing is read, cleaned or deleted outside the music folder** of a drive.
- **Online lookups send an album's title and artist, nothing else.**

## Translations

The texts of the interface are English in the code; each language has one catalogue, `scripts/l10n/<language>.json`. To fix a translation, edit its value there and run `python3 scripts/l10n/build.py --check`. Most catalogues were machine-translated and never read by a native speaker: corrections are welcome. `scripts/l10n/README.md` explains how to add a text or a language.

## Changes

- Keep changes small and tested; say in the pull request what you ran and what you could not check.
- Add a line to `CHANGELOG.md`.

## License of what you send

TuneMender is under the [PolyForm Noncommercial License 1.0.0](LICENSE), free for any noncommercial use, with its author's [notice](NOTICE) kept on every copy. The helper and build files listed in that notice use the [MIT License](third-party/build-scripts-LICENSE.txt). Third-party code keeps its own licence. By sending a change you agree that it is offered under the licence of the files you contribute to, and that the author of TuneMender may also offer your contribution under other terms, as they do for the rest of the code.
