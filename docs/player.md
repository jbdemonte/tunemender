# The player

The player sits across the bottom of the window and slides up when music starts. The **Listening queue** is a column at the right of every page: you never leave the page you are on to listen. Press **L** to fold the queue to a narrow band, or to open it again.

## Start listening

- Double-click a track, or click **Play** on an album, an artist, a genre, a decade, a folder or a composer, or a playlist. **Shuffle** plays what the page shows in a random order.
- **Play next** and **Add to the queue**, in the menu of an album or a track, keep what is playing.
- Drag tracks or albums to the queue column. A line marks where they will land. Dropped on the player itself, they play at once.
- Open a file from the Finder with TuneMender: MP3, M4A, FLAC, WAV, AIFF, CAF and AAC, the formats ffmpeg decodes (see below), M3U, M3U8, PLS, XSPF, WPL or ASX playlists, and CUE sheets. If TuneMender was closed, the small player comes up alone and plays the file. A button of its title bar opens the large window.

The play, next and previous keys of the keyboard and the buttons of a headset command the player. The Control Centre shows the track, its cover and its position.

macOS cannot decode Ogg Vorbis, Opus, WMA, Monkey's Audio, WavPack, Musepack, TTA, TAK, DSD, AC-3, DTS, MP2 or Matroska audio. ffmpeg decodes them as they play: nothing is copied to the disk, and the track starts at once. Without ffmpeg these tracks stay greyed in the queue. Every one of them belongs to the collection, as do WAV, AIFF, CAF, AAC and M4B, which macOS reads itself.

## Music in the Finder

Choose **Services › Play with TuneMender** to start the selection, or **Add to TuneMender's Queue** to keep the current track playing. Both services wait for your saved queue to return at launch. Adding to an empty queue leaves the first song ready to play. These services take music, not skins or visualizations.

You can also drop a folder on the Dock icon. The Finder may offer **Open With** on folders. TuneMender follows the order of names in each folder, including subfolders, and reads audio files and CUE sheets. A sheet can point outside the folder. Hidden items, packages and symbolic links are skipped. One selection can scan up to 100,000 entries and collect 20,000 audio files or sheets. Each playlist is read up to 5,000 entries. After duplicates are removed, up to 5,000 tracks join the queue. A notice tells you if anything was cut short.

Opening a `.tmviz` asks you to confirm the visualization. Opening a `.tmskin` checks the booth skin and asks before replacing an existing file. TuneMender has priority for both types. Your own choice of app in the Finder takes precedence.

## Bookmarks and global shortcuts

Use **Bookmarks** to save the current track or a web link. Right-click a queue selection to bookmark several tracks. Open the list to rename, drag to reorder, remove, play, add to the queue or locate a moved file. A CUE segment or console song keeps its own identity. Web links open in your browser only when selected.

Enable **Global shortcuts** in **Settings › General**. Hold Control and Option with X to play, C or Space to toggle playback, V to stop, Z or Left for previous, B or Right for next, Up and Down for volume and M to mute. The list shows the keys for your keyboard layout. Select a replacement or Off in each row. A conflict with another app marks only that shortcut unavailable. The shortcuts leave the live booth alone.

## The collection

The collection is browsed six ways, with the same gestures: **Albums**, **Artists**, **Genres**, **Years**, **Folders** and **Composers**. Click a family, a decade, a folder or a composer to see its albums, then an album to see its tracks; the back arrow returns one level.

- **Years** gathers the albums by decade, the most recent first, and those whose year is unknown under **No year**.
- **Folders** follows the folders of the disk as they are laid out, for each location of the collection; a folder with one subfolder and no album of its own is shown with it ("Rock / 70s").
- **Composers** reads the `COMPOSER` tag; a tag naming several composers ("Bach; Mozart", "Bach / Mozart") counts for each. An index made before composers were read shows them as the files are read again: **Read everything again**, in Settings › Collection, reads the whole collection once more and finds them all.

## Other audio formats

WAV, AIFF, AIFC, CAF, AAC and M4B are read by macOS. WMA, Monkey's Audio, WavPack, TTA, TAK, Musepack, Matroska audio, AC-3, E-AC-3, DTS, DSD (DSF and DFF), MP2, AU, AMR, Speex, Shorten and Ogg (`oga`) are read by ffmpeg. All of them are part of the collection: titles, artists, albums, numbers, years, genres and composers are read from their tags, and their duration is measured. Files ffmpeg reads are asked once, off the main thread and at most four at a time; an unchanged file is not asked again. A Matroska file that carries moving pictures is left out.

These formats are read-only: nothing is written in them, and the tools that fix tags, covers, names and numbers leave them alone without an error. Sending an album to a drive turns each of them into an MP3. A cover image lying in the folder (`cover.jpg`, `front.jpg`, `folder.jpg`…) is used; a picture embedded in a file read by ffmpeg is not extracted. Without an ffmpeg that reads the format, the track is still listed under its file name and is read again once such an ffmpeg is there.

## CUE sheets

An album kept as one audio file and a `.cue` sheet is shown as the tracks of the sheet: title, artist, album, number, year and genre come from the sheet. Each track plays from its `INDEX 01` to the start of the next one, or to the end of the file; the position and the length shown are those of the track, and a seek or a loop stays inside it. Two neighbouring tracks of the same file follow each other without a blank: the file is not loaded again.

The sheet may name its file with another extension (`.wav` written, `.flac` present). One file uses one sheet; when several name it, the first by name is read. A sheet whose file is absent is ignored, as is a sheet with a single track: the file then stays a single track. `INDEX 00` is ignored, several `FILE` lines are read, unknown lines are skipped, and the text is UTF-8 (with or without a byte order mark) or Windows-1252. A `.cue` opened from the Finder puts its tracks in the queue.

Each track of a sheet becomes its own MP3 on the way to a drive, cut at its passage and tagged from the sheet. The audio file and the sheet are never written. The tools that fix tags, covers, names and numbers leave these tracks alone without an error. A cover image lying in the folder (`cover.jpg`, `front.jpg`, `folder.jpg`…) is used.

## Console music and tracker modules

The bundled ffmpeg includes Game Music Emu for Game Boy (GBS), NES (NSF and NSFE), Super Nintendo (SPC), Mega Drive (GYM), PC Engine (HES), MSX (KSS), Atari 8-bit (SAP), ZX Spectrum and CPC (AY), and uncompressed VGM. Its libopenmpt decoder accepts MOD, XM, S3M, STM, IT, MPTM, MED, MTM, 669, DBM, AMS, FAR, ULT, PTM, OKT, AMF, DSM, MDL, MT2, PSM and UMX. The automated sound tests use original, generated files. Compatibility with individual game rips and tracker variants varies.

Add the folder to the collection or open the file from the Finder. Each song in a multi-song console file gets its own queue entry, favorite and listening history. Modules play through once. TuneMender reads titles, composers and game names where available, and looks for artwork in the folder. The original files stay untouched.

Playback renders stereo at 44.1 kHz. A stored duration takes precedence. For a console song without one, **Settings → Sound → Console music** defaults to three minutes of playback followed by an eight-second fade. The player marks this duration with **~**. Seeking can take a moment while the emulator replays the beginning. An MP3 sent to a drive uses the same song, duration and fade. Exporting an M3U writes one ordinary path for all the selected songs from the same file.

A custom ffmpeg needs the corresponding demuxer. Refresh the collection after switching to a build that can read more formats. The mixing decks require audio that macOS can decode directly.

**Outside this pack.** VGZ needs gzip decompression, disabled in this build. SID needs a separate GPL decoder. PSF, USF, GSF, 2SF and streamed game audio need other backends such as vgmstream. MIDI needs a synthesizer. Composition projects (SAV, LSDSNG, UGE, FUR, DMF) and ROMs (GB, GBC) stay outside the collection. DSF means DSD, SND means AU, and YM and SNDH are outside the supported formats.

## The queue

- Click a line to choose it, double-click to play it. Hold **⌘** or **⇧** to choose several, and drag them to reorder.
- **Delete** removes what is chosen. Under the pointer, a line shows a heart and a cross. A right-click offers play, favorite and remove.
- **Clear queue** keeps the track being played. **Shuffle** changes the order of play, not the order of the lines.
- **Save as playlist…** keeps the tracks of the collection, in that order.
- **⌘Z** undoes a removal, a clearing, a reordering or an addition. **⇧⌘Z** redoes it. The music is not cut while the track being played is still in the queue put back.

## Favorites and History

A heart in the player and on the lines of tracks marks a favorite. Two lists sit above your playlists:

- **Favorites** holds the tracks you marked.
- **History** takes a track once half of it, or four minutes, has been heard.

Both play, shuffle and go to a drive as a playlist does. They also hold files opened from the Finder that are in no collection, for as long as the file is there. Nothing is written in the music files.

## Playlists

**Export as M3U…**, in the File menu and in the menu of a playlist, writes an `.m3u8` file that other players and car stereos read. Favorites and History are exported the same way.

To import an `.m3u`, `.m3u8`, `.pls`, `.xspf` (XSPF), `.wpl` (WPL) or `.asx` (ASX) file, use the File menu or right-click **New playlist**. The tracks the collection holds become a playlist. Paths are read as the file writes them: relative to the playlist, absolute, `file://` URLs or Windows separators. TuneMender says how many tracks were not found and how many `http` links were ignored.

## Local network and media

**Settings › Local network** has separate controls for [music servers](097-servers.md) and the [experimental web remote](097-remote.md). Use the remote only on a trusted home network. HTTP sends track details, searches and pairing codes in clear text. Select the Mac's private interface and turn on **Web remote**. Scan the QR code or open the displayed address and enter the eight digits. Compare the six digits on both screens before approving the phone on the Mac. Choose **Library** and use your keyboard to type or dictate a title, artist or album. Tap **▶** to play or **＋** to queue the song.

Open [MIDI songs and movies](097-media.md) from Finder. Use the movie window to select a soundtrack or subtitles. Open the **Window** menu to dock artwork, lyrics, sleep, Enhancer or [Studio](097-studio.md). The Studio shares the player's picture. It has AVS recall keys, GOOM cube controls, MilkDrop Sharp Retina and local pack import.

## File Info and sound

Right-click an MP3 in the queue or library or use File Info in the Classic playlist. Compare both ID3 versions and copy fields in either direction. **Save a Copy** needs a new filename. **Edit Original** asks for confirmation with the fields and file. Check any Latin-1 or length warnings before writing. A full backup is kept on the Mac. Use **Undo** in that same window before changing files. A file currently in use, on a remote volume, reached through a link or split by a CUE sheet cannot be edited in place.

While playing a tagged track, use **Settings › Sound** to remember an equaliser for its genre. An album setting takes precedence, then genre, then the general curve. The Enhancer adjusts fidelity, ambience, stereo width, dynamic boost and bass. Choose speakers or headphones. The DJ booth still manages its own deck levels.

## Lyrics

The **Lyrics** button of the player shows the words of the track when its file carries them in its tags, or when an `.lrc` file of the same name sits beside it. Timed lyrics follow the music. Click a line to move there. When the local sources are empty, choose **Search LRCLIB**. Automatic fallback is optional. It sends the artist, title, album when present and duration. See [lyrics and docked windows](097-modules.md).

## Visualizations, large player, mini player

- **V** opens the large player, with the visualization as the page. **F** opens the visualization in full screen. **Escape** leaves.
- The visualization button of the player opens a menu: visualization in this window, in full screen, or in a new visualization window that you can drag to another screen.
- On first launch, choose the main window or the mini player alone. Change this later in **Settings › General**. Closing the question opens the main window and asks again next time.
- **Detach the player** opens the mini player. Drag the queue or equaliser by its title bar to any side of the player or the other attached module. If the screen is too small, the chosen layout returns when there is room.
- The window button hides or shows the main window. When the mini player is alone, its cross puts it away and the music continues. Click the Dock icon to bring back the main window with the player attached.
- Right-click the title bar or open the Classic options menu to toggle **Keep above other windows**, on by default.
- The mini player can wear a Classic skin (`.wsz`): see [Classic skins](classic-skins.md).

### MilkDrop, GOOM and AVS

Press **S** in the large player or in full screen. Browse a tab, search by name or folder and choose a result. **Escape** leaves without switching. The arrows and automatic changes stay in that engine. Choose **TuneMender** for the original Metal scenes. **Settings › Visualizations** also switches engines and remembers the last working preset for each.

- **MilkDrop (projectM)** starts with three original presets and requires accelerated OpenGL 4.1.
- **GOOM** runs automatically. Each of the eight commands triggers an effect once, then the sequence continues.
- **AVS** comes with 35 classic presets and fades between them over two seconds of playback.

Use the folder button in **S** or **Settings › Visualizations**. For a pack such as Cream of the Crop, unpack it yourself and copy the `.milk` files and subfolders into `~/Library/Application Support/TuneMender/MilkDrop/`. Put binary `.avs` files (0.1 or 0.2) in the adjacent `AVS/` folder. Refresh the list. The app downloads nothing for these engines. It skips symbolic links, including linked folders, hidden entries and packages. Each file may be up to 2 MiB. A scan stops at 20,000 presets, 100,000 entries or 32 levels per folder tree.

Only use presets from trusted sources. The renderer runs separately to contain crashes and has no security sandbox. External images, fonts, native plug-ins (SVPs), Convolution, Texer II and Text are unavailable. Presets that need them may look different or fail. If the renderer stops, the player returns to Metal and playback continues. Choose the engine again to retry. If OpenGL was unavailable, retry in Settings.

The image follows the player's stereo signal before its final equaliser, or the room mix when the booth is on air. Windows following the player share one rendering, cropped to fit. Fixed and independent windows keep native scenes. Playback pauses freeze the picture. Closing or hiding the last full-size view stops the renderer.

## The equaliser

The equaliser opens from the button beside the lyrics in the player, and from the same button in the large player and in the mini player. It comes as a popover in the window and as a module of its own beside the mini player: drag it to any side of the player or the attached queue, or leave it free. Ten bands go from 31 Hz to 16 kHz, and a preamp at their left gives level back, or takes more away. Raising a band lowers the whole volume by as much, so that nothing distorts.

The curve above the bands shows their combined response from 20 Hz to 20 kHz, including the preamp and before the automatic volume reduction.

When a track of an album plays, a switch under the bands, **Keep this setting for this album**, keeps the curve being heard for that album, with the album's name beside it. It comes back by itself whenever one of the album's tracks plays, and **Album setting** then stands near the title of the panel. Turned off, the album's setting is forgotten and the sliders return to the genre setting if available, then the general one. A file opened from the Finder that names no album is offered nothing. The settings are kept in `album-sound.json` in the app's folder, never in the music.

When the queue is empty, the **Equaliser** button in **Settings → Sound** opens the same controls.

## Presets of your own

The menu of the equaliser holds the twelve presets of origin and the curves you save. **Save as a preset…** keeps the curve being heard under a name. Saving under the same name replaces its curve. **Delete “…”** removes the chosen saved name and keeps the bands where they are, even if they match a factory preset. The list is shared by the window and the mini player and is found again at the next launch. A preset never changes the preamp.

## Sound

The **Sound** tab of the equaliser panel, in the window and in the mini player, holds the other ways the player shapes the sound. They are all off by default; **Reset** puts them back, with the protection against distortion on.

| Setting | What it does |
|---|---|
| **Balance** | Makes one side louder than the other. **Left** and **Right** say which way; a double click goes back to the middle. |
| **Mono** | Both sides play the same sound, for one earphone or one speaker. |
| **Speed** | Plays the track from half to double its speed, without changing its pitch. A double click plays it as recorded, and the rate then shows in the line of the track, after its format. |
| **Pitch** | Higher or lower, in semitones, without changing the speed. A double click goes back to the recorded pitch. |
| **Night listening** | **Light** or **Strong**: loud passages are turned down and quiet ones up, so that a low volume stays clear. |
| **Room** | Adds the sound of a small room, a large room or a concert hall around the music. |
| **Headphones** | **Gentle** or **Strong**: brings a little of each side into the other, as speakers do. For old records with instruments far left or right. The sound in the middle keeps its level. |
| **Protect from distortion** | Holds back the peaks that the equaliser or the preamp would push too far. It is on by default and only acts when something would distort. |

The button of the equaliser is lit when the equaliser is on, or when one of these settings is at work.

The Night listening graph shows how an input level becomes an output level, with the diagonal marking equal levels.

## Listening comfort

- **Sleep timer.** The moon of the player and of the large player stops the music in 15, 30, 45, 60 or 90 minutes. The volume goes down over the last 20 seconds, then the music pauses where it is and the volume comes back. **At the end of this track** stops at the end of the track being played instead. A pause by hand cancels the timer. The mini player has the same menu in its title bar.
- **Stop after this track.** In the menu of the track being played in the queue, in the Dock menu and in the sleep menu: the next track is made ready, paused at its start, without a fade.
- **Loop a passage.** A first press marks A, a second B (at least one second after A), a third takes the loop away. The reading goes back to A when it reaches B, and the marks and the passage show on the bar of the track. Changing the track or jumping outside A–B takes the loop away. The mini player has the command in the menu of its bar.
- **Unplugged output.** When the headphones or the chosen output are unplugged, the music pauses instead of going on through the speakers of the Mac. A setting of **Settings › Sound**, on by default.
- **Long tracks.** A track of 20 minutes or more starts again where it was left, whether it comes from the queue or from a click. A notice says **Resumed at …** and offers **From the start**. The place is kept at a pause, a track change, a stop, a quit and every 30 seconds. **Previous** starts the previous track at its beginning.
- **Menu bar, Dock and notifications.** Three settings of **Settings › General**, under **Player**: the player beside the clock of the menu bar; the cover of the track being played on the Dock icon; a notification for each new track when TuneMender is not the active application.

## Settings

The sound is set in **Settings › Sound**:

| Setting | What it does |
|---|---|
| **Sound output of the player** | Sends the player to a sound card, a speaker or headphones while the rest of the Mac keeps its output. If that output is unplugged, the music goes on through the system's. |
| **Pause when the headphones or the chosen output are unplugged** | On by default: the music pauses when the card it was sounding on disappears, before the sound can leave through another one. Off, it goes on through the system's output. |
| **Fade between tracks** | Off, or 1 to 12 seconds. **Not inside an album** keeps the tracks of one album joined, as on the record. |
| **Even out the volume between tracks** | Choose Off, Track or Album. Track prefers ReplayGain, R128 or Sound Check. Album uses consistent album gain and peak tags or measures the indexed album together. With no indexed album it uses the matching queued tracks. Disable measurement to leave untagged files alone. Boost is optional and needs peak headroom. |

In **Settings › General**, under **Player**:

| Setting | What it does |
|---|---|
| **Resume where I left off** | At launch the player finds its queue, its track and its place again, paused. |
| **Resume long tracks where they were left** | On by default: a track of 20 minutes or more starts again a little before the place it was left. A notice offers **From the start**. |
| **Keep a history of what I listen to** | Off, nothing more is added to History. |
| **When TuneMender opens** | Choose the main window or the mini player for the next launch. |
| **Keep the mini player above other windows** | The mini player stays over the other applications. |
| **Show the player in the menu bar** | The player sits beside the clock, with the track, its cover, the position, the transport and the volume. **Open TuneMender** brings the window back. |
| **Show the cover of the album on the Dock icon** | The Dock icon shows the cover of the track being played, squared, with the icon of the application in its corner. |
| **Announce each new track with a notification** | A notification with the title, the artist, the album and the cover when a track begins while TuneMender is not the active application. Asking for the permission comes first; refused, the setting goes back off. |

## Keys

| Key | Action |
|---|---|
| **Space** | Pause or resume |
| **←** / **→** | Move back or forward in the track |
| **⌘←** / **⌘→** | Previous or next track |
| **L** | Fold or open the queue |
| **E** | Show or hide the equaliser of the mini player |
| **V** | Large player |
| **F** | Visualization in full screen |
| **⇧P** | New visualization window |
| **⇧F** | Close the visualization windows, or bring them back |
| **M** | Mixing booth |
| **⌘Z** / **⇧⌘Z** | Undo, redo |
