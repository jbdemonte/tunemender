# The mixing booth

*[En français](mixing.fr.md)*

**Mixing**, in the left column (or the `M` key), opens two decks and a mixer over the whole
window. Leaving it (`Esc`) lets it play: a bar at the bottom of the window brings you back. The
player and the booth never sound together: starting one stops the other. The booth only reads
your music; it writes nothing into the collection.

Every control explains itself: rest the pointer on it for half a second. These hints can be
turned off in the settings of the booth; they still come while the Option key is held.

## From one track to the next, in thirty seconds

1. At the bottom, in **Music**, find a track and click **A** beside it (or drag it onto the left
   deck). Press **Play**.
2. Find the next track and click **B**.
3. Deck B says it is ready: click **Mix to B** on it (the same button sits on the line between
   the decks and the music). Deck B comes in, the crossfader goes across by itself, and deck A
   stops. Pressing Play on B instead starts it over A: both play, and the crossfader chooses
   which one is heard.

That is all. The line between the decks and the music always says what is going to happen:
which track comes next, how (on the beat when the two tempos are close, as a simple fade
otherwise) and how long it takes.

## Simple or Advanced

At the top left. **Simple** shows what is needed to go from one track to the next: the record,
Cue, Play, Sync, the tempo, the volumes, bass, mids and treble, the crossfader. **Advanced** adds
gain, the filter, marks, loops, key lock, Brake and Spin, and the headphone controls.

Going from one to the other never changes the sound. A setting that is not at rest shows as a
small label under the title of the deck, even when its control is hidden: a click puts it back
to rest, **Reset** does so for all of them, smoothly.

## Finding music

Under the decks, **Music** is a table: cover, title, artist, album, a note and its colour, BPM,
key, length, and where the track stands (on a deck, in a list, already played). On the left,
where to look: **Prepared**, the whole collection, an album, an artist, a genre, a playlist, or
what was **already played**.

- Type a few letters in the search (`⌘F`).
- Click the name of a column to sort.
- **A** or **B**, when the pointer is on a row, puts the track on that deck. A double click puts
  it on the deck that is not playing. It can also be dragged onto a deck or a list. `⌘` click
  or `⇧` click takes several rows: dragged, they go together.
- From the keyboard: `↑` `↓` walk through, `⇧←` and `⇧→` put on A or B, `↩` adds to what plays
  next.
- Right-click a row to write a **note** (80 letters) and a **colour** for the track. They stay in
  the booth, in its own folder, and are never written into the music.
- **Prepared** at the top of the left column is the list made ready before the evening: drop
  tracks on it, reorder them from their right-click menu. It is kept for the next launch, unless
  “Keep the lists between sessions” is off.
- **Find tempos and keys** reads the tracks listed (500 at most) to fill the BPM and Key columns
  ahead of time. Without it, a tempo and a key are found when the track reaches a deck.
- Click the **Key** column to sort by the Camelot wheel. A key badge is full when the track mixes
  with the key of the deck the room hears, and outlined otherwise.
- The filter beside the search keeps tracks within **6 % of the tempo of deck A or B**, in
  **compatible keys**, or both. Both together are **Goes well next**: compatible keys first, then
  the closest tempo, with the tracks already played dimmed.

A deck the room hears is protected: hold Option to replace its track.

On each side, **Up next on A** and **Up next on B** are the queues of the decks: drop tracks
there, reorder them by dragging, fold them away to leave room for the table. The arrow at the
head of a list says whether the next track starts by itself. Both queues come back at the next
launch, like the Prepared list, unless “Keep the lists between sessions” is off.

The decks play everything the player reads: MP3, M4A, FLAC, WAV, AIFF, CAF and M4B, and, through
the ffmpeg TuneMender uses, Ogg, Opus, WMA, Monkey's Audio, WavPack, console music and tracker
modules. Without ffmpeg those files stay greyed, with the reason under the pointer.

## Going to the next track

The line has three commands:

- **Mix now** (“Mix to B” once the booth knows where it goes): the transition starts at once.
- **At the end of the track**: one transition, when the track nears its end.
- **Auto mix**: the booth plays by itself, from one deck to the other, taking what comes next
  from the lists.

When both tempos are known and within 8 % of each other, the incoming track takes the tempo of
the other and comes in on the beat. Otherwise the two cross in a simple fade: never a silence
between them. **Cancel** drops a request, or comes back in one second to the track that was
leaving. Taking the crossfader during a transition gives you the hand, without a jump. The
length of a transition is set in the settings of the booth.

Thirty seconds before the end of a track the room hears, its time turns red and the booth warns
you if nothing is ready to follow.

## A deck

- **Play**, and **Cue**: stopped, Cue sets the starting point where the track is, or plays from
  that point for as long as it is held; playing, it goes back to it and stops.
- **The record** turns with the music. Turn it with the pointer, or slide two fingers over it on
  the trackpad, to scratch.
- **Tempo**: the slider, down is faster. **+** and **−** (Advanced) push the track or hold it
  back for as long as they are pressed.
- **Tap** (Advanced) reads a tempo from taps: four are enough, the last eight are averaged, and
  **Keep** gives the track the tempo found, on the beat where its first beat already sits.
- **The tempo of a track** is found the first time it is loaded, then kept, with its cue point,
  its marks and its key. If it is read twice too fast or too slow, or if the beats fall beside
  the kick, right-click the tempo: the correction is kept too. The same menu moves the grid by
  10 ms a click, or 1 ms with Shift held.
- **Sync** takes the tempo of the other deck. The button says where things stand: “Same tempo”
  when the speeds match, “In step” when the beats fall together too. While it is lit the deck
  is kept on the beat of the other one: it is played a touch faster or slower, never more than
  1.5 %, and never while your hand is on the record. If the two come too far apart the button
  says “Realign”, and a press brings them back. It follows the tempo the app has found: when
  that tempo is wrong, so is the result, and “Follow the beat” can be switched off in the
  settings of the booth.
- Under the title, small labels say what the deck is doing: playing, **in the room** (told from
  what is set: it plays, and its volume and the crossfader let it through), up next. With headphones set up,
  the **Room** and **Headphones** switches sit on the same line and show where the deck is sent.
- In Advanced: **Marks 1 to 8** in two rows of four, the automatic **Loop** with its row of
  lengths from 1/8 to 32 beats and the arrow that brings back the last loop, manual **In**,
  **Out**, **Exit / Reloop**, beat jumps, **Slip**, held loop rolls, **Key lock** (notes keep
  their pitch when the tempo changes), the **key shift** of ±6 semitones with **Match key**,
  reverse, **Brake** and **Spin**.
- Right-click a mark to **name it** (24 letters) or **remove it**. The cue point, the marks, the
  last loop and the key stay with the track from one session to the next.

The two strips at the top show both tracks sliding under a fixed line, lows, mids and highs each
in their colour, with the beats and the number of each bar: line the beats of one up with those
of the other. The magnifiers show from 4 to 16 seconds.

## Marks, loops and jumps

**Quantize** (Advanced, on by default) makes marks, loops and beat jumps land on the nearest
beat when the tempo of the track is known. It is one switch for the whole booth.

A loop can be made by hand: **In** sets its start, **Out** its end and starts it. **Exit /
Reloop** lets it go where the track is, or, with no loop going, brings the last manual loop back.
The automatic loop lasts as many beats as the size lit in its row, from one eighth to thirty-two.

**◀** and **▶** jump by 1, 2, 4, 8, 16 or 32 beats, chosen in the menu between them; a jump
always lands on the grid, and inside a loop it moves the loop with it.

**Slip** lets the track go on silently while a loop, a scratch, reverse or a brake holds the
sound: let go, and it is found where it would have played. Held backwards with Slip, it is a
censor. The four **Roll** buttons loop a quarter, half, one or two beats for as long as they are
held, with Slip by default.

## Keys

A key is written on the **Camelot wheel** (`8A`, `8B`…) by default, in notes (`Am`, `C`) or both,
as chosen in the settings of the booth. Two keys mix well when they are the same key, neighbours
on the wheel in the same mode, or the same number in the other mode. The key badge of a deck and
of the music table follows that rule: full when the two mix, outlined when they do not.

The **key shift** moves the notes of one deck by up to six semitones without changing its tempo,
with the same grains as Key lock; moving it lights Key lock. **Match key** takes the smallest
shift of two semitones at most that makes the deck mix with the other one, and does nothing when
there is none. The compatibility shown also takes into account the other deck's key shift and,
while Key lock is off, its tempo: a track played 6 % faster is one semitone higher.

## The mixer

Per deck: treble, mids and bass (each cuts all the way), the volume fader and its meter; in
Advanced, gain and a filter (to the left the highs go, to the right the lows). In the middle,
the level of the room in decibels, with a red lamp when it is too loud, and its volume. At the
bottom, the crossfader.

While a control is held, its value shows. A double click puts it back to rest; Shift makes it
ten times finer. Nothing moves by accident: a plain click on a knob changes nothing, a click
beside the cap of a fader does not make it jump, and the wheel of the mouse only acts once the
pointer has rested on the control.

## Levels

The booth evens out the level of the tracks. A track's correction is read from its tags when they
carry one (ReplayGain, R128, the Sound Check of iTunes); without a tag, the level is measured on
the sound read for the booth: a gated RMS over 400 ms blocks, aiming at −14 LUFS, which is an
approximation and is documented as one. The correction is kept with the track's sheet, within
±12 dB, and shows under the **Gain** knob. That knob stays yours: at the middle it adds nothing.
The meters of a deck show the level after both of them. The setting **Even out the level of the
tracks** turns all of this off, and is on by default.

## Headphones

To hear a track before the room does, the Mac needs **a second sound output**: a screen with
sound, a USB sound card, USB headphones. (Its loudspeakers and its headphone jack are one and
the same output.) Choose the room and the headphones in the settings of the booth. The headphone
button of a deck sends it to the headphones, and the **Room** button beside it, under the title of the deck, lets it into
the room: both, either one, or neither. Put the loudspeaker out to hear a track in the
headphones alone; **Mix to** that deck lights it again. **Cue/Mix** (Advanced) goes
from what is pre-listened to what the room hears. Wireless outputs play late: too late to
beat-match by ear.

With one output only, **Split cue** (off by default) sends the room in mono to the left and the
pre-listening in mono to the right: a cable in Y does the rest. It is ignored as soon as a second
output is chosen.

## Effects and microphone

Two effects, each on deck A, deck B, the microphone or the whole mix: echo, reverb, flanger,
phaser, sweep, crusher, roll and gate, timed in beats of the track. Delay ping-pong sends its
repeats from one side to the other, reverb freeze holds the tail for as long as it is on, and
transform chops the sound in time, from a quarter note to a sixteenth note. An effect that is on
shows at the top of the booth, even when its tab is closed.

The microphone has its level, bass, treble, a low cut, and **Talkover**: how much the music
gives way when someone speaks. macOS asks the first time whether TuneMender may listen; it only
listens while the microphone is open, which the booth recalls at the top.

## Pads

The **Pads** tab holds eight large pads. Drop a sound on one from the Finder or the music table:
a copy is kept in the booth's folder, never read from the collection while playing, and the first
thirty seconds are used. Right-click a pad for its name, its mode (One shot, While held or Loop),
its level, or to empty it. The pads go out with the room, after the crossfader and before the
limiter, and are recorded. Each pad has a key: none is set until one is chosen in the Keys panel.

## Screens

The **Screens** tab shows every panel, live and small. Open one on any screen, in a window or in
full screen, choose its visualization, let it change by itself, send it to black and bring it back.
Nothing shows on a projected screen but its visualization.

## Already played

**Already played** is kept evening after evening in the booth's own folder: one evening runs until
more than two hours pass without a track in the room, and the last sixty are kept. Each play says
when it entered the room and how long it was heard there, and on which deck.

Choose an evening at the top of the list. **Save as a playlist** makes a playlist of its tracks in
the order they played. **Export the track list…** writes a text file, one `HH:MM  Artist — Title`
line per play, and a `.cue` sheet beside it when that evening was recorded, with each track's time
counted from the start of the recording.

## Recording

**Rec** saves the room mix, including the microphone, before the player's equaliser, balance
and volume are applied. Choose M4A, WAV or FLAC, depending on what macOS supports.
When recording stops, a text file and a cue sheet appear beside the recording. Both list
the time each track entered the mix. You can turn them off in settings.

## The settings of the booth

The button with sliders, at the top right, holds what is set once:

- **Sound**: the output of the room, that of the headphones, split cue on one output, the
  microphone, the level of the tracks evened out, and the track list written beside a recording.
  Leave **Room** at its default to follow the player's output, general equaliser, balance and volume.
  Album settings stay with the player. Muting the player also mutes the room, even while the meters
  show the mix. Choosing a device explicitly or splitting one output for cue gives you the original
  mix. The player's settings never affect the cue signal.
- **Decks**: record or CD player for each (a record takes a moment to start and to stop; the rim
  of a CD wheel pushes or holds back, its top scratches), the range of the tempo (±6 to ±50 %),
  the crossfader fading or cutting, Quantize, and keeping the lists between sessions.
- **Auto mix**: the length of a transition, in beats.
- **Look**: the skin, the way keys are written (Camelot, notes or both), the hints. The size of the
  booth is not a setting: drag the handle between the booth and the music under it, and the decks,
  the mixer and the waveforms grow or shrink together; a double-click on it comes back to the usual size.
- **Controller**: the controllers seen, **Use this controller**, **Learn…** and **Forget every
  link**.

## Keys

The keyboard button at the top shows the letters for your keyboard layout. By default, on a US
keyboard, `1 Q W E` are cue, play, sync and
loop of deck A, `A S` hold it back and push it; `8 I O P` and `K L` do the same for deck B; the
left and right arrows move the crossfader; `M` starts “Mix now”.

To change a shortcut, open the keyboard button, click the key beside an action and press the
key you want. Escape cancels. If another action already uses the key, the two swap keys. For
example, assigning `A` to Play or pause on deck A moves Hold back on that deck to `Q`. Your
choices are saved for the next launch. The arrow beside each key restores its default.
“Restore all defaults” resets every shortcut.

## A controller

A MIDI controller plugged into a USB port can drive the booth. Opening the booth for the first
time starts listening; the controllers seen are listed in the settings of the booth, under
**Controller**, with **connected** or **not connected** beside their name. **Use this
controller** turns one on or off; each controller keeps its own table of links.

To link a command, press **Learn…** beside the controller, click the command in the sheet (Deck
A, Deck B, Mixer, Pads or Music), then move a button, turn a knob or slide a fader on the
controller. The first control moved is linked; the sheet shows it beside the command (“Note 12 ·
ch. 1”). Escape cancels while a command is waiting. A right-click on a command, or its cross,
removes its links; **Forget every link** clears the whole controller.

Notes are read as buttons; a note-on at velocity 0 is a release. Knobs and faders are absolute
(0 to 127 becomes 0 to 1, and a pitch bend uses its 14 bits) unless the values seen while
learning show a relative encoder, which is then recognised on its own. A fader only takes over
once it passes the value already on screen (within 3 %), so loading a track never makes the
volume jump. A jog wheel can be linked to **Scratch**, to **Push or hold**, or to walking through
the music; its movements are applied at most 120 times a second. A command may have several
controls, and moving a control to another command detaches it from the first.

When a controller is in use, a small keyboard appears at the top of the booth; its tooltip gives
the controller's name, and it blinks when a message arrives.

The lights and displays of a controller are not driven: TuneMender only listens.

## Skins

Six looks ship with the booth: Night club, Brushed steel, Walnut & brass, Neon, Sorbet and
Terminal. In **Settings of the booth › Look** you can choose one, duplicate it, import a `.tmskin`
file, or open the folder of skins. A skin is a small JSON file, and you can write your own: the
colours, the style and size of the controls, and the layout of the booth. The guide
[Writing a skin](skins.md) shows how, with two complete examples.
