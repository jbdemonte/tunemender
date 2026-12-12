# Classic skins

The detached player can wear a **Classic skin**: a `.wsz` file, the skins made for the skinnable players of the late 1990s. These are the skins of Winamp 2 and of the Classic mode of Winamp 5; TuneMender reads them with code of its own, runs nothing they contain, and has no tie to the makers of those players.

A skin changes how the detached player looks, never what it does: the music, the queue, the equaliser and the settings are TuneMender's, the same as in the window. The mixing booth keeps its own skins.

## Get one and use it

Public collections hold tens of thousands of them, for example [the Winamp Skin Museum](https://skins.webamp.org/). A skin belongs to its author: being online does not make it free to share again.

- **Settings › Visualizations › Classic player skins**: **Import a Classic skin…** takes a `.wsz`, a `.zip`, or a folder that holds the pictures of a skin. A file or a folder can also be dropped on the list, and a `.wsz` opened from the Finder lands there.
- After an import, the **report** of the skin tells what was found. **Use this skin** puts it on; **Not now** keeps the skin in use.
- **TuneMender Classic (built in)** is a skin of TuneMender's own, always there.
- **TuneMender player** puts the usual detached player back. The same choice is in the options menu of the Classic window: **Use the TuneMender player**.
- Imported skins are copied, unchanged, into the `ClassicSkins` folder of TuneMender's support folder. **Remove** deletes that copy and takes the skin out of the list; the file you imported stays where it was.

## The three windows

The skin dresses the three modules of the detached player: the **main window**, the **equaliser** and the **playlist** (the queue). They stick together and move together like the usual modules; **Window › Put the detached player back in place** brings them back side by side on the screen.

- **Main window**: previous, play, pause, stop (pause, back to the start of the track; the queue stays), next, eject (opens files). The long bar moves in the track, the small ones set the volume and the balance. **Shuffle** and **Repeat** are the player's own; Repeat goes off ↔ all, and *repeat one* is in the options menu. **EQ** and **PL** show or hide the equaliser and the playlist. A click on the time shows the time left. A click on the small visualiser goes from the spectrum to the waveform, then to nothing; it moves only while music plays and the window is in sight.
- **Options menu** (the small button at the top left, or a right click): repeat, time left, visualization, **Size** (1× to 4×: every pixel of the skin becomes a square of 1 to 4 points), the report, the TuneMender player, the settings.
- **Equaliser**: its ten sliders and its preamp move TuneMender's equaliser, bands 31 Hz to 16 kHz. Old skins print 60 Hz … 16 kHz under the sliders: what you hear is TuneMender's ten bands. **ON** turns the equaliser on or off; **PRESETS** opens the presets, yours, a reset and **Keep this setting for this album**. **AUTO** does nothing in TuneMender.
- **Playlist**: a double click plays a track; a click, ⇧ and ⌘ select; the buttons at the bottom open the menus **Add**, **Remove**, **Select**, **Misc** and **List**. Its bottom-right corner resizes it by steps of the skin.
- A double click on a title bar, or its small button, folds a window into its strip; once more unfolds it.
- A skin may give its windows a shape of their own (the file `REGION.TXT`): outside that shape the window is transparent. Its title bar always moves it.

**Keys**: **L** shows or hides the playlist, **E** the equaliser, as in the usual detached player. With **Show keyboard focus in Classic windows** (in the same settings), **Tab** goes from button to button of a Classic window that has the keyboard, **Space** presses, the arrows move a slider. VoiceOver reads every button and slider of the three windows.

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
- `TuneMender Classic.wsz`: the built-in skin, to change at will.

Paint over the templates, keep the file names, put them in a ZIP whose extension is `.wsz`, and import it. The coordinates come from the [webamp](https://github.com/captbaritone/webamp) project (MIT license).

## Limits

- Classic skins only: no Modern skins, no plugins, no visualization studio, video or media library windows.
- The skin's cursors and fonts are not used; the playlist is written in the Mac's font, in the skin's colours.
- The visualiser of a Classic window is the small one of the skin. TuneMender's own visualizations stay in the large player and in their windows.
