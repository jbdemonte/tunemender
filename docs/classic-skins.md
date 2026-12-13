# Classic skins

The mini player can wear a **Classic skin**: a `.wsz` file, the skins made for the skinnable players of the late 1990s. These are the skins of Winamp 2 and of the Classic mode of Winamp 5; TuneMender reads them with code of its own, runs nothing they contain, and has no tie to the makers of those players.

A skin changes how the mini player looks, never what it does: the music, the queue, the equaliser and the settings are TuneMender's, the same as in the window. The mixing booth keeps its own skins.

## Get one and use it

Public collections hold tens of thousands of them, for example [the Winamp Skin Museum](https://skins.webamp.org/). A skin belongs to its author: being online does not make it free to share again.

- **Settings › Visualizations › Classic player skins**: **Import a Classic skin…** takes a `.wsz`, a `.zip`, or a folder that holds the pictures of a skin. A file or a folder can also be dropped on the list, and a `.wsz` opened from the Finder lands there.
- After an import, the **report** of the skin tells what was found. **Use this skin** puts it on; **Not now** keeps the skin in use.
- **TuneMender Classic (built in)** is a skin of TuneMender's own, always there.
- **TuneMender player** puts the usual mini player back. The same choice is in the options menu of the Classic window: **Use the TuneMender player**.
- Imported skins are copied, unchanged, into the `ClassicSkins` folder of TuneMender's support folder. **Remove** deletes that copy and takes the skin out of the list; the file you imported stays where it was.

## The three windows

Drag the playlist or equaliser by its title bar to any side of the mini player or the other attached module. **Window › Put the mini player back in place** reattaches free modules and preserves existing attachments.

The options menu includes **Keep above other windows** and **Skin**. You can also drop a `.wsz` file on the mini player. To open the mini player alone at launch, choose it in **Settings › General**. Its cross then puts it away while music continues. Click the Dock icon to reopen the main window.

- **Main window**: previous, play, pause, stop (pause, back to the start of the track; the queue stays), next, eject (opens files). The long bar moves in the track, the small ones set the volume and the balance. **Shuffle** and **Repeat** are the player's own; Repeat goes off ↔ all, and *repeat one* is in the options menu. **EQ** and **PL** show or hide the equaliser and the playlist. A click on the time shows the time left. A click on the small visualiser goes from the spectrum to the waveform, then to nothing; it moves only while music plays and the window is in sight.
- **Options menu** (the small button at the top left, or a right click): repeat, time left, visualization, **Size** (0.5× to 4× by half steps: every pixel of the skin becomes a square of half a point to 4 points), the report, the TuneMender player, the settings.
- **Equaliser**: its ten sliders and its preamp move TuneMender's equaliser, bands 31 Hz to 16 kHz. Old skins print 60 Hz … 16 kHz under the sliders: what you hear is TuneMender's ten bands. **ON** turns the equaliser on or off; **PRESETS** opens the presets, yours, a reset and **Keep this setting for this album**. **AUTO** switches the album's own setting: lit, the setting being heard is kept for the album playing, as **Keep this setting for this album** does; a second click forgets it, and the album is heard with the general setting again. It stays lit while the album has a setting of its own; with no album playing it does nothing.
- **Playlist**: a double click plays a track; a click, ⇧ and ⌘ select; the buttons at the bottom open the menus **Add**, **Remove**, **Select**, **Misc** and **List**. Its bottom-right corner resizes it by steps of the skin.
- A double click on a title bar, or its small button, folds a window into its strip; once more unfolds it.
- A skin may give its windows a shape of their own (the file `REGION.TXT`): outside that shape the window is transparent. Its title bar always moves it.

**Keys**: **L** shows or hides the playlist, **E** the equaliser, as in the usual mini player. With **Show keyboard focus in Classic windows** (in the same settings), **Tab** goes from button to button of a Classic window that has the keyboard, **Space** presses, the arrows move a slider. VoiceOver reads every button and slider of the three windows.

The title in the main window is written with the skin's own letters. The skin's letters know only the Latin alphabet: accents are dropped (É shows as E), and a title in another script is written in the Mac's font. **Titles in the system font** always uses the Mac's font.

## The report

**Report…** in the settings, or **Skin report…** in the options menu, lists every file of the skin and what became of it:

- **Compatible**: every picture TuneMender uses is there.
- **Compatible, with stand-ins for missing pictures**: some pictures are missing or unreadable; TuneMender's built-in skin lends its own. The window works the same.
- **Partial**: the main window picture is missing.

Files a skin may hold that TuneMender does not use are named as such: cursors (`.cur`), the pictures of the media library, video and visualisation studio windows (`MB.BMP`, `VIDEO.BMP`, `AVS.BMP`), generic windows (`GEN.BMP`), fonts, read-me files. **Copy the report** puts it on the clipboard; **Save as JSON…** writes it to a file, without any path or music of yours.

A Modern skin (`.wal`) is refused: TuneMender reads only Classic skins.

## Safety

A skin is read, never run: TuneMender takes its pictures (BMP) and three text files (`PLEDIT.TXT` for the playlist's colours, `VISCOLOR.TXT` for the visualiser's, `REGION.TXT` for the shapes), and leaves the rest. An archive is checked before anything is decoded: at most 32 MB, 512 files, 128 MB once unpacked, 16 MB a file, pictures of at most 4096 × 4096; links, encrypted entries and paths that climb out of the archive are refused, and an archive inside the archive is never opened. A skin that breaks these rules is refused whole, and the skin in use stays.

## Make one

**Save the author kit…** in the settings writes a folder, **TuneMender Classic kit**, in the folder you choose, with:

- `templates/`: one BMP per picture of a skin, at its size, each part in a colour of its own;
- `COORDINATES.md`: the rectangle of every part of every picture, and the format of the text files;
- `webamp-LICENSE.txt`: the licence of the webamp project, where those coordinates come from: keep it with them if you pass them on;
- `TuneMender Classic.wsz`: the built-in skin, to change at will.

Paint over the templates, keep the file names, put them in a ZIP whose extension is `.wsz`, and import it. The coordinates come from the [webamp](https://github.com/captbaritone/webamp) project (MIT license).

## HD pictures

A Classic skin is drawn at one pixel per skin pixel: at large sizes and on Retina screens, each of its pixels becomes a visible square. A skin may also carry **HD pictures**: the same pictures, **redrawn** with more pixels, which TuneMender uses when the size and the screen ask for more detail than the BMPs hold. An enlarged copy of a BMP adds nothing: only redrawn pictures make a skin sharper. **HD pictures** in the settings turns their use on or off.

A skin with HD pictures stays an ordinary Classic skin: its BMPs are all there, and players that know nothing of HD pictures read it as before.

### The description file

Beside `MAIN.BMP` (in the same folder of the archive), a file named `TUNEMENDER-HD.JSON` lists the HD pictures. Two versions are read.

Version 1, one density for every picture:

```json
{ "version": 1, "resource_scale": 4,
  "assets": { "main.bmp": { "path": "hd/4x/main.png", "logical_size": [275, 116] } } }
```

Version 2, one or more densities per picture, and optional information:

```json
{ "version": 2,
  "metadata": { "name": "Example HD", "author": "Artist", "license": "See credits", "description": "…" },
  "assets": { "main.bmp": { "logical_size": [275, 116],
      "variants": { "2": { "path": "hd/2x/main.png", "quality": "redrawn" },
                    "4": { "path": "hd/4x/main.png" } } } } }
```

- The keys of `assets` are the names of the skin's BMPs (`main.bmp`, `cbuttons.bmp`, `eqmain.bmp`, `pledit.bmp`…), in any case. `logical_size` is the size of that BMP, in its pixels.
- The densities are 2, 4 and 8. `quality` is optional: `redrawn`, `upscaled`, `mixed` or `unknown`.
- Numbers are integers written without a fraction or an exponent: `4`, not `4.0` or `4e0`.
- The file is at most 256 KB.

### Where the files go and their sizes

- Every path starts with `hd/`, is written in printable ASCII without `:` or `\`, is at most 255 characters long, has at most four parts (`hd/a/b/file.png`), none of them empty, `.` or `..`, and ends with `.png`. For example, `hd/2x/main.png` and `hd/4x/main.png`.
- A picture of density d measures exactly the BMP's size times d: `MAIN.BMP` is 275 × 116, so its 2× picture is 550 × 232 and its 4× picture 1100 × 464.
- The files in `hd/` never replace a BMP: a skin that carries the description file reserves its `hd` folder for them.
- A picture of the description may be missing: when the description gives the same picture at another density, that one is tried; when none can be read, the BMP is drawn for it. The report says so.

### Kinds of PNG

Accepted: still PNG, grey, RGB, palette, grey with alpha and RGBA, at the depths PNG allows. Refused: interlaced and animated PNG, files with an unknown required part, and files larger than the skin's limits (at most 4096 × 4096 pixels). Colour profiles and gamma are ignored: pictures are read as sRGB.

Transparency never opens a window: where the BMP is opaque, the window stays opaque. Only `REGION.TXT` shapes a window, as for every Classic skin.

### What is drawn

Three densities count; the note under **HD pictures** in the settings says the one drawn now, and the report of the skin in use the one each picture used:

- **asked**: the screen pixels per skin pixel, from the size and the screen (2× on a Retina screen gives 4);
- **drawn**: the density the windows are drawn at, at most 8;
- **used**, for each picture: the density of the HD picture it was taken from.

When the size and the screen ask for no more than one pixel per skin pixel, the BMPs are drawn. Otherwise the windows are drawn at the asked density, rounded up. When the skin's largest density is lower and divides it, it is drawn at that density and the screen enlarges it exactly. Each picture takes the smallest of its HD pictures that is dense enough, else the largest it has; a picture made at another density is reduced or enlarged to the one drawn. When the pictures would take too much memory (192 MiB in all for the prepared pictures and what the windows show of them — a limit on the HD pictures, not on the app), the density drawn goes down, and the settings say so. Reading one picture may use up to 128 MiB more while the windows are prepared: a picture that needs more is set aside ("too large to prepare"). A playlist whose size in skin pixels times the density squared passes 4 194 304 pixels is drawn at 1× rather than at a high density.

### The report

The skin's report has one line for the description file, then one per HD picture: provided, with its density, or unreadable with the reason (missing, wrong size, a kind of PNG refused…). A picture marked provided has had its PNG header read: it can still fail when it is read whole, as the windows are prepared. Under **In use now**, the report of the skin in use says what each picture was drawn from, and such failures.

Vector pictures (SVG) are not read yet: a `vectors` entry is noted and set aside.

## Limits

- Classic skins only: no Modern skins, no plugins, no visualization studio, video or media library windows.
- The skin's cursors and fonts are not used; the playlist is written in the Mac's font, in the skin's colours.
- The visualiser of a Classic window is the small one of the skin. TuneMender's own visualizations stay in the large player and in their windows.
