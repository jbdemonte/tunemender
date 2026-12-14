# Extra windows for the mini player

## Arrange the player

Open the **Window** menu and choose **Cover**, **Lyrics**, **Sleep timer**, **Studio** or **Enhancer**. If the mini player is still inside TuneMender, choosing a module detaches it. A checkmark beside a module means its window is open. Click the checkmark or the window's close button to put that window away. Playback and the other windows continue.

Drag the title strip near the top, bottom, left or right edge of the player, queue, equaliser or another module. For a side-by-side arrangement, line up the top edges. For a vertical stack, line up the left edges. Release within 22 points of the aligned position to attach the window. An attached window follows its parent. You can attach another window to it and move the pair together.

Drag a title away to detach that part of the arrangement. Use the window edges to resize a module. The player remembers the size, attachment, free position and visibility separately for each window. The queue and equaliser keep their existing settings. All windows follow the player's always-on-top choice and remain available when the main window is hidden in solo mode.

When space permits, the player moves a window away from obstructed positions and back onto a connected screen. A window whose parent is hidden can still be used. Reopening its parent restores the attachment if the edge is clear. Changing the Classic scale resizes the extra windows relative to the scale at which you last sized them. Minimum sizes keep the controls usable.

- **Cover** follows the current artwork and preserves the picture's proportions.
- **Lyrics** shows the same text and playback position as the player's lyrics button.
- **Sleep timer** shares the moon button's timer. Closing either view leaves the timer running.
- **Studio** follows the current visualization. Full screen temporarily separates its window from the group.
- **Enhancer** changes the processing of the current player. Closing the controls leaves your sound settings in effect.

## Set a sleep timer

Select 15, 30, 45, 60 or 90 minutes, or enter a whole number from 1 to 1440. Choose **Fade to pause**, **Pause** or **Stop**, then click **Start the timer**. The first choice is the default. It lowers the volume gradually over the last 20 seconds and pauses where you were. **Pause** preserves the volume. **Stop** pauses and returns to the beginning of the track. The player restores its normal volume after a fade.

The countdown shows minutes, then seconds for the final minute. Set a new duration and click **Change the timer** to replace the deadline. **At the end of this track** uses the player's existing stop-after-track option. It replaces the countdown. **Cancel the timer** cancels either choice. A manual pause or stop also clears the timer.

## Find and follow lyrics

The player first checks the track's embedded lyrics. If there are none it reads a matching file alongside the song, for example `Morning.lrc` for `Morning.flac`. It then checks saved matches on this Mac. A timed lyric follows the song and highlights the current line. Click a line to seek. Untimed text can be selected and copied.

When no lyrics are available, open **Lyrics** and choose **Search LRCLIB** for a single search. To allow automatic lookups for missing lyrics while playing, enable **Look up missing lyrics automatically** under **Settings → General → Lyrics**. This option starts off. Disable it there to stop automatic searches. A manual search remains available.

A [LRCLIB search](https://lrclib.net/docs) sends the artist, title, album when available, and track duration. The app supplies its name and version. The local file path stays on the Mac. A search needs an artist, title and known duration of up to one hour. Plain filenames cannot replace missing tags. A result must match both artist and title and be within two seconds of the duration. If several versions qualify, select the album and duration you want. An instrumental match is marked as such. The LRCLIB link identifies the source record.

Changing tracks cancels an outstanding request. Searches run one at a time. If the service asks the player to wait, try again later. An offline search leaves the local lyrics and playback alone. A unique match or a choice you make is saved in TuneMender's local Lyrics folder. **Clear saved lyrics** in Settings removes those matches, including instrumental results. It leaves music tags and sidecar files intact.

## Use MacAmp HD skins

Open **Settings → Visualizations → Classic player skins**. Choose **Import a Classic skin…** for a single `.wsz` or `.msz`, or drop the file on the mini player. You can also open it with TuneMender in Finder. Inspect the preview and the report before choosing **Use**.

For the [upstream MacAmp HD Skins pack](https://github.com/alexrel/macamp-skins/releases/latest), download `MacAmp-HD-Skins.zip` yourself. Click **Import a skin pack…** and choose the ZIP or its extracted folder. TuneMender also finds skins inside a `.macampplugin` directory. The preview lists the proposed names, name conflicts, identical files already present and skipped resources. Confirm with **Import**. Different skins with the same name receive a number. The same bytes import only once. Select a skin from the list to use it.

The importer reads the embedded `.msz` files as data. It never installs or runs a plugin. A pack and its enclosed archives share a limit of 512 entries and 128 MiB of expanded data. A ZIP is limited to 32 MiB and each entry to 16 MiB. The existing pixel and memory limits apply to all pictures. Unsupported optional resources fall back to the built-in appearance.

MacAmp's 4× PNG sheets share the coordinates of the Classic player at one quarter of their size. The main picture measures 1100 × 464 pixels. TuneMender retains the original pictures for the HD renderer and derives a smaller version for previews and standard resolution. Classic BMP sheets and `TUNEMENDER-HD.JSON` continue to work. A generic GEN frame dresses additional windows when supplied. Studio prefers AVS artwork. The native frame is used when neither is available.

A supported Windows CUR cursor or ANI animation follows the matching Classic control. Animation timing comes from the skin and stops when the pointer leaves the control. Missing or unreadable cursor resources leave the standard pointer in place.
