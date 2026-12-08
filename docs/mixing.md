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

Under the decks, **Music** is a table: cover, title, artist, album, BPM, length, and where the
track stands (on a deck, in a list, already played). On the left, where to look: the whole
collection, an album, an artist, a genre, a playlist, or what was **already played**.

- Type a few letters in the search (`⌘F`).
- Click the name of a column to sort.
- **A** or **B**, when the pointer is on a row, puts the track on that deck. A double click puts
  it on the deck that is not playing. It can also be dragged onto a deck or a list. `⌘` click
  or `⇧` click takes several rows: dragged, they go together.
- From the keyboard: `↑` `↓` walk through, `⇧←` and `⇧→` put on A or B, `↩` adds to what plays
  next.
- **Find the tempos** reads the tracks listed (500 at most) to fill the BPM column ahead of
  time. Without it, a tempo is found when its track reaches a deck.

A deck the room hears is protected: hold Option to replace its track.

On each side, **Up next on A** and **Up next on B** are the queues of the decks: drop tracks
there, reorder them by dragging, fold them away to leave room for the table. The arrow at the
head of a list says whether the next track starts by itself.

The decks play MP3, M4A, FLAC and WAV.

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
- **The tempo of a track** is found the first time it is loaded, then kept. If it is read twice
  too fast or too slow, or if the beats fall beside the kick, right-click the tempo.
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
- In Advanced: **Marks 1 to 4**, **Loop** with **½** and **2×**, **Key lock** (notes keep their
  pitch when the tempo changes), reverse, **Brake** and **Spin**.

The two strips at the top show both tracks sliding under a fixed line, lows, mids and highs each
in their colour, with the beats and the number of each bar: line the beats of one up with those
of the other. The magnifiers show from 4 to 16 seconds.

## The mixer

Per deck: treble, mids and bass (each cuts all the way), the volume fader and its meter; in
Advanced, gain and a filter (to the left the highs go, to the right the lows). In the middle,
the level of the room in decibels, with a red lamp when it is too loud, and its volume. At the
bottom, the crossfader.

While a control is held, its value shows. A double click puts it back to rest; Shift makes it
ten times finer. Nothing moves by accident: a plain click on a knob changes nothing, a click
beside the cap of a fader does not make it jump, and the wheel of the mouse only acts once the
pointer has rested on the control.

## Headphones

To hear a track before the room does, the Mac needs **a second sound output**: a screen with
sound, a USB sound card, USB headphones. (Its loudspeakers and its headphone jack are one and
the same output.) Choose the room and the headphones in the settings of the booth. The headphone
button of a deck sends it to the headphones, and the **Room** button beside it, under the title of the deck, lets it into
the room: both, either one, or neither. Put the loudspeaker out to hear a track in the
headphones alone; **Mix to** that deck lights it again. **Cue/Mix** (Advanced) goes
from what is pre-listened to what the room hears. Wireless outputs play late: too late to
beat-match by ear.

## Effects and microphone

Two effects, each on deck A, deck B, the microphone or the whole mix: echo, reverb, flanger,
phaser, sweep, crusher, roll and gate, timed in beats of the track. An effect that is on shows
at the top of the booth, even when its tab is closed.

The microphone has its level, bass, treble, a low cut, and **Talkover**: how much the music
gives way when someone speaks. macOS asks the first time whether TuneMender may listen; it only
listens while the microphone is open, which the booth recalls at the top.

## Screens

The **Screens** tab shows every panel, live and small. Open one on any screen, in a window or in
full screen, choose its scene, let it change by itself, send it to black and bring it back.
Nothing shows on a projected screen but its scene.

## Recording

**Rec** writes what the room hears, voice included, to an M4A or WAV file of your choice.

## The settings of the booth

The button with sliders, at the top right, holds what is set once:

- **Sound**: the output of the room, that of the headphones, the microphone.
- **Decks**: record or CD player for each (a record takes a moment to start and to stop; the rim
  of a CD wheel pushes or holds back, its top scratches), the range of the tempo (±6 to ±50 %),
  the crossfader fading or cutting.
- **Auto mix**: the length of a transition, in beats.
- **Look**: the skin, the size (compact, 100, 125 or 150 %), the hints.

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

## Skins

Six looks, in the settings of the booth: Night club, Brushed steel, Walnut & brass, Neon, Sorbet
and Terminal.
