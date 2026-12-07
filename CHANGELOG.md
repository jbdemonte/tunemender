# Changelog

## Unreleased

- Player: the progress bar glides with the sound instead of moving twice a second.
- **Panels.** A button in the player (or ⇧P) opens a floating window that shows nothing but the scene: drag it to another screen or a projector, two clicks put it in full screen there, two more bring it back. Each panel follows the scene of the player, keeps one of its own, or changes by itself; the main window keeps the keyboard, the collection and the player. ⇧F closes the panels or brings them back as they were.
- **List of the tracks.** Over the large player it is resized by any edge or corner, hidden and shown again with the list button, and sent to a floating window of its own that can sit on another screen. A click on the collection in the sidebar, or the waveform button, leaves the large player.
- **The card of a scene.** In the choice of scenes, a “?” under the pointer shows who made a scene, its version, date and license, and lets you save a copy of its file or, for a scene of yours, delete it (to the Trash). The same from its menu in Settings.
- **A scene dropped again updates the one in place**: same name by the same author, or a file a browser renamed “(1)”.
- Fixed: a single `.tmviz` dropped on the window showed an empty preview.
- **Each channel and the time between two pictures, for scenes.** `s.left`, `s.right` and their crests `s.peakLeft`, `s.peakRight` for meters; `s.delta` for what must last the same on every screen. The two meters of *Valve amplifier* now follow the left and the right; each box of *Speakers*, each speaker of *Boombox* and each ear of *Headphones* plays its own channel.
- **Pictures in scenes.** A scene may carry up to four pictures, written after its code in its one file, and draw over them what lives with the music: `image(s, n, uv)` and `imageAspect(s, n)`. Settings › Visualizations adds and removes them; the format stays `tmviz 1`. Each picture has a constant of its name (`IMG_plate`); all the pictures of a scene together are bounded, as is what one drop may bring.
- **No dark line around a cut-out picture**: what is between a picture and the hole beside it keeps the colour of the picture.
- **Photographs marked as turned** by a camera are written upright by **Add an image…**; such a file written by hand is refused with the way out, where it was silently not drawn.
- **`smoothstep` the same on every Mac**, whichever of its two bounds is the larger.
- **Scenes say more of themselves.** The header of a scene takes a version, a date, an address and a license beside its author; the supplied scenes carry their version and their date, and all of it shows in Settings and when scenes are dropped on the window.
- **License.** TuneMender is under the PolyForm Noncommercial License 1.0.0: free to use, change and share for any noncommercial purpose, with the notice of its author kept on every copy.
- **Scenes by drag and drop.** Drop `.tmviz` files, or a `.zip` that holds some, on the window: each plays with the music before anything is added, and you tick those to keep, all at a glance or one at a time in large (arrows to go on, space to keep or not). A scene can be renamed there, so that it does not take the place of one you have. Escape goes one step back and asks before closing; a button starts the music. An archive is read without being unpacked.
- **Dot-matrix display**, a new scene: the orange panel of a pinball machine, with the name of the track going by in dots. Valve amplifier, Lava lamp and Arcade hall are drawn again, truer to the real things; Northern lake and Aquarium follow the music much more.
- **Ten more scenes.** Northern lake, City storm, Aquarium, Turntable (the cover of the track is the label of the record), Valve amplifier, Lava lamp, Rose window, Marquee (the name of the track in lights), Murmuration and Arcade hall; and Wormhole, a passage through space at full speed.
- **Scenes.** Three new ones: a jukebox of the 1940s with its arch of light and bubbles, an old wooden television with coloured snow and channels that change, and the bat and ball in colour. The robot of the side scroller jumps over the pits and stops to dance. The falling blocks now play a real game (pieces turn, slide, drop, lines clear, next piece shown) over columns that follow the music, and the gamepad is redrawn as a photograph of matt plastic on a desk.
- **Scene picker.** The search field takes the keyboard as soon as the picker opens. Scenes can print the name of the track in capitals with `nameplate(s, uv)`; the gamepad wears it.
- **Volume of the player.** A loudspeaker and a slider in the bar of the player and in the large player set how loud the music is without touching the volume of the Mac; a click on the loudspeaker cuts the sound or puts it back.
- **Visualizations.** While a track plays, the bar of the player shows the shape of the whole track; `V` opens a large player (the scene as the page itself, with the cover, the track and the queue over it; a slider darkens the list, which can be dragged by its title and resized by its corner, the up and down arrows go to the previous and next track, ⌘← and ⌘→ to the previous and next scene), `F`, or two clicks on the scene, a full screen of visualization as players of the 2000s had (two clicks again, or Escape, leave it). A hundred and forty-one scenes are supplied (bars, oscilloscope, tunnel, vortex, fire, aurora…); where they are chosen a field searches them by name or description; in full screen `S` shows them all, the up and down arrows go from one to the next, each as a moving thumbnail, in the large player as well; they can follow one another by themselves at each track or every 30 seconds, 1, 2, 5 or 10 minutes, at random or in order.
- **Scenes are plug-ins.** Each scene is one text file (`.tmviz`) that only draws; files dropped in the folder of visualizations show up at once and are read again each time they are saved, a mistake is shown with its line in Settings › Visualizations. A guide with a ten-minute tutorial, the full reference, recipes and three commented examples is in `docs/visualizations.md` (French: `docs/visualizations.fr.md`) and opens from the settings.
- Player: the space bar pauses and resumes; Command with the left or right arrow goes to the previous or next track.
- A click outside a text field ends the typing: the search field no longer keeps the keyboard.
- Collection: a cover under the pointer shows a button to delete the album, as on a drive.
- Deleting, fixing or shrinking an album no longer stops the music when another album is playing.
- MP3s are produced at a constant bitrate of 128 (compact), 192 (high, the default), 256 (very high) or 320 kbit/s (excellent), instead of "high, standard, compact" variable levels; saved players move to the nearest one. An MP3 is never encoded again at or below the bitrate produced.
- Settings: the advanced options of a player are a section like the others, no longer folded and cramped; "Re-encode large MP3s" says what it gains and what it costs, and its threshold is one of the bitrates MP3s are made at (128, 192, 256, 320 kbit/s), MP3s at that bitrate included.
- The collection is read behind the window as the app starts: the first click on it no longer freezes the window.
- A genre opens on a page of its own, as an artist does: its name with a way back to the genres, "Play all", "Send to drive", its styles as tabs, and the album pages come back to it.
- The rows of a drive shown as a list play and delete under the pointer, as its tiles do.
- An album cut short on the drive is marked "partly on the drive" in the collection, not "on the drive", and its page offers to send it again.
- Fixed: a file given a cover, then an album name or a number, was counted twice in "files changed" and "files written".
- Albums can be dragged to a drive from every view: the grid, the page of an artist, the results of a search, the page of an album (its cover, its tracks); an artist or a genre dragged carries all its albums. The menu of an album is the same everywhere. On a drive, the cover of the album page can be dragged to another drive.
- **Albums of the same title.** Some cars play two albums that bear the same title ("Greatest Hits") as one, tracks mixed. They are now pointed out on a drive; "Fix" gives each an album name of its own ("Greatest Hits (Queen)"), which can be changed on the page of the album first. When an album is sent where its title is taken, a dialog offers such a name, or to keep the title. A setting of the player turns it off. Nothing changes in the collection, which still knows these albums on the drive.
- "Refresh" on a drive (its "…" menu, and a right-click on its tile) reads it again: what was changed from the Finder shows.
- Fixed: after a drive or the collection had been read, nothing in the window answered a click any more (the panel of the reading, gone from sight, still took them).
- **Several drives.** With more than one drive plugged in, "Send to drive" asks which one, and albums can be dropped on any drive of the left column, open or not. Albums of the open drive can be copied to another drive ("Copy to…", or a drop on its tile): sorted out by album tag, converted for the player of the destination, nothing changed on the drive they come from.
- **One look everywhere.** Same page heads, corner radii, card backgrounds, fields, empty pages, notices and floating cards on every screen; the online searches for covers and tags use the common dialog; refusals show as notices in the corner instead of stock alerts; deleting is red and never one Return key away.
- The search of a page no longer takes the keyboard when the page opens.
- An MP3 encoded again to weigh less is called "MP3 made lighter", not "Conversion MP3 → MP3".
- The card of the transfer lists what waits, with a cross to take an album out of the queue.
- Sending: an album cut short on the drive can be sent again; "Stop" lets the file at hand end; quitting or cancelling a job on the collection no longer cuts a file being written to the drive.
- Numbering: only albums numbered from 1 to the last without a gap are taken for a single disc; the journal records each renaming.
- **Sending in the background.** Albums sent to the drive are followed in a card at the bottom right; meanwhile the collection stays free to browse and play. Albums asked for while sending join the queue (buttons, or a drop on the drive or on the card). The drive is locked until the end.
- Drive: an album numbered straight through but split over several discs by stray tags is flagged, and "Fix" renames its files and removes the disc numbers. Scanning shows the folder being read.
- **Safer with your collection.** A folder of the collection can no longer be opened as a drive, nor a drive added as a location; symbolic links are never followed when fixing, cleaning or deleting; a location and one of its subfolders cannot both be locations. Quitting during a job waits for the file being written. `tunemender fix` converts to MP3 only with `--convert`. Adding a cover to an old MP3 with ID3v1 tags only keeps its title, artist and album.
- Collection: header with its name, a switch Albums / Artists / Genres, tracks, size and when it was last read; "Refresh" can read the whole collection, one location or one folder. Music played from the collection goes on when a drive is ejected, opened or fixed.
- **Nothing to install.** A release now carries its own ffmpeg, built by the project for the formats TuneMender converts. Settings › General says which ffmpeg is used and its version; a path given there still comes first.
- Collection: the precise genres of a family are in one "Style" menu instead of a row that ran off the window; menu rows no longer miss clicks while music plays; the album shown from the player is framed more visibly; the genre view no longer comes up empty before genres are read. "Fix all" says why each album is fixed.
- Collection: it comes first in the sidebar; a pencil on it opens its window (name, locations with their path, change a folder, remove, add, show one location only). The view switch, sort, selection and search moved into the window toolbar.
- **Players, not only cars.** A profile lists the formats the player reads; anything else is converted to MP3 on its way to the drive and pointed out when it is already there. Ready-made profiles: "Plays everywhere", "Recent car stereo", "Portable player". Each drive gets back the profile it was last prepared with.
- **Music folder per drive.** An external disk asks which folder holds the music; nothing is read, cleaned or deleted outside it. Any drive can be given one from its menu.
- **Safer cleanup**: only folders that hold music are cleaned; playlists, lyrics and cue sheets are kept.
- ID3v2.3 tags on request; the "compilation" flag is written in albums by various artists.
- ffmpeg: its path can be set, MacPorts is searched, it is found again without restarting, and the app says when it is missing. A file that needs converting is refused, and listed, rather than copied as it is.
- A very long file name keeps its extension.
- Welcome screen in three steps; larger player with a draggable line; no more blue focus ring around buttons.
- The cover of a collection album can be searched with your own words and picked among the results.
- Interface in 27 languages, chosen in Settings › General.
- Any removable drive: SD card, USB stick or external disk, each shown as what it is, with its format.
- New settings window and sidebar; closing the window quits.

## 0.1

- First version: checks and fixes the music of a drive, manages a collection over several places, sends albums to the drive.
