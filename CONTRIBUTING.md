# Contributing

Thank you for helping. TuneMender is a small project: an issue describing what your player does wrong with a file is already a contribution.

## Building and testing

```sh
brew install taglib ffmpeg
make build     # build/TuneMender.app
make test      # swift test, including the check of every translation
make release   # the application to hand out: builds its own ffmpeg first (scripts/build-ffmpeg.sh), needs create-dmg
```

To change what the shipped ffmpeg reads, edit the options at the top of `scripts/build-ffmpeg.sh`; never add `--enable-gpl` or `--enable-nonfree`, which `make release` refuses.

The tests never touch a real drive or a real collection: they work in temporary folders, on the small files of `Tests/TuneMenderCoreTests/Fixtures`.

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

TuneMender is under the [PolyForm Noncommercial License 1.0.0](LICENSE): free for any noncommercial use, with the notice of its author ([NOTICE](NOTICE)) kept on every copy. By sending a change you agree that it is offered under the same license, and that the author of TuneMender may also offer it under other terms, as they do for the rest of the code.
