# Translations

One catalogue per language: `<language>.json`, named like the macOS language (`de`, `pt-BR`, `zh-Hans`).

```json
{
  "strings": { "English text as written in the code": "translation" },
  "plurals": { "%lld tracks": { "one": "%lld track", "other": "%lld tracks" } }
}
```

- The key is the English text. `fr.json` is complete and a good second reference for meaning.
- Keep every `%@` (a text put in at run time). With several, they are numbered (`%1$@`, `%2$@`) and may be reordered.
- Some texts are fragments joined to others (they start or end with a space, or with punctuation): keep the
  space and the role of the punctuation.
- Plurals give the forms your language has (`one`, `few`, `many`, `other`: see `FORMS` in `build.py`), each with `%lld`.
- Not translated: TuneMender, MusicBrainz, format names (MP3, FLAC, FAT32…).

Check your work, then build the app:

```sh
python3 scripts/l10n/build.py --check
make build
```

To add a language: add its catalogue, its plural forms in `build.py`, and its line in `AppLanguage.all`
(`Sources/TuneMenderApp/SettingsViews.swift`).
